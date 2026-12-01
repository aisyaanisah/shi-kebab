-- =====================================================================
-- SKEMA DATABASE POS SHI KEBAB & SHI CROFFLE  (PostgreSQL 13+)
-- Cakupan: kasir, struk, rekap harian/bulanan, pengeluaran, stok
-- (pemakaian otomatis via resep + manual), kontrol anti-bocor tortilla.
-- =====================================================================

-- ---------- Master ----------------------------------------------------
CREATE TABLE outlets (
  id            SERIAL PRIMARY KEY,
  name          TEXT NOT NULL,
  address       TEXT,
  receipt_footer TEXT DEFAULT 'Terima kasih, selamat menikmati!',
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE users (
  id          SERIAL PRIMARY KEY,
  outlet_id   INT NOT NULL REFERENCES outlets(id),
  name        TEXT NOT NULL,
  role        TEXT NOT NULL CHECK (role IN ('owner','manager','cashier')),
  pin_hash    TEXT NOT NULL,
  active      BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE categories (
  id         SERIAL PRIMARY KEY,
  name       TEXT NOT NULL UNIQUE,
  sort_order INT NOT NULL DEFAULT 0
);

CREATE TABLE menu_items (
  id          SERIAL PRIMARY KEY,
  category_id INT NOT NULL REFERENCES categories(id),
  name        TEXT NOT NULL UNIQUE,
  unit        TEXT NOT NULL DEFAULT 'Porsi',        -- Porsi / Pcs / Box
  price       NUMERIC(12,0) NOT NULL CHECK (price >= 0),
  is_kebab    BOOLEAN NOT NULL DEFAULT false,       -- dipakai audit tortilla
  active      BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE ingredients (
  id        SERIAL PRIMARY KEY,
  code      TEXT UNIQUE,                            -- mis. 'TORTILLA' untuk audit
  name      TEXT NOT NULL UNIQUE,
  unit      TEXT NOT NULL,                          -- Kg, Pcs, Lembar, Pouch, ...
  group_name TEXT,                                  -- Shi Kebab / Jajanan / Croffle / Kemasan
  min_stock NUMERIC(12,3) NOT NULL DEFAULT 0,       -- batas status RESTOCK
  active    BOOLEAN NOT NULL DEFAULT true
);

-- Resep: bahan yang dipakai per 1 unit menu (dasar pemakaian otomatis)
CREATE TABLE recipes (
  menu_item_id  INT NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
  ingredient_id INT NOT NULL REFERENCES ingredients(id),
  qty_per_unit  NUMERIC(12,4) NOT NULL CHECK (qty_per_unit > 0),
  PRIMARY KEY (menu_item_id, ingredient_id)
);

-- ---------- Transaksi penjualan --------------------------------------
CREATE TABLE orders (
  id             BIGSERIAL PRIMARY KEY,
  outlet_id      INT NOT NULL REFERENCES outlets(id),
  order_no       TEXT NOT NULL,                     -- mis. 20261130-001
  cashier_id     INT REFERENCES users(id),
  business_date  DATE NOT NULL DEFAULT CURRENT_DATE,
  status         TEXT NOT NULL DEFAULT 'paid' CHECK (status IN ('paid','void')),
  total          NUMERIC(12,0) NOT NULL DEFAULT 0,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  voided_at      TIMESTAMPTZ,
  void_reason    TEXT,
  receipt_printed_count INT NOT NULL DEFAULT 0,     -- cetak / cetak ulang struk
  UNIQUE (outlet_id, order_no)
);
CREATE INDEX ON orders (outlet_id, business_date);

CREATE TABLE order_items (
  id            BIGSERIAL PRIMARY KEY,
  order_id      BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  menu_item_id  INT NOT NULL REFERENCES menu_items(id),
  item_name     TEXT NOT NULL,                      -- snapshot nama saat dijual
  qty           INT NOT NULL CHECK (qty > 0),
  unit_price    NUMERIC(12,0) NOT NULL,             -- snapshot harga saat dijual
  subtotal      NUMERIC(12,0) GENERATED ALWAYS AS (qty * unit_price) STORED
);
CREATE INDEX ON order_items (order_id);
CREATE INDEX ON order_items (menu_item_id);

CREATE TABLE payments (
  id            BIGSERIAL PRIMARY KEY,
  order_id      BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  method        TEXT NOT NULL CHECK (method IN ('cash','qris','grabfood','gofood','shopeefood')),
  amount        NUMERIC(12,0) NOT NULL CHECK (amount >= 0),
  cash_received NUMERIC(12,0),                      -- hanya untuk cash
  change_given  NUMERIC(12,0)
);
CREATE INDEX ON payments (order_id);

-- ---------- Kas -------------------------------------------------------
CREATE TABLE expenses (
  id            BIGSERIAL PRIMARY KEY,
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  business_date DATE NOT NULL DEFAULT CURRENT_DATE,
  description   TEXT NOT NULL,                      -- es batu, gas, kresek, dll
  amount        NUMERIC(12,0) NOT NULL CHECK (amount > 0),
  created_by    INT REFERENCES users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX ON expenses (outlet_id, business_date);

-- Tutup kas harian (opsional): cocokkan uang fisik di laci dengan sistem
CREATE TABLE daily_closings (
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  business_date DATE NOT NULL,
  cash_counted  NUMERIC(12,0),
  note          TEXT,
  closed_by     INT REFERENCES users(id),
  closed_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (outlet_id, business_date)
);

-- ---------- Stok (buku besar pergerakan) -----------------------------
-- Satu tabel untuk semua pergerakan. Sisa stok = SUM(qty).
-- qty positif = masuk, negatif = keluar.
CREATE TABLE stock_movements (
  id            BIGSERIAL PRIMARY KEY,
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  ingredient_id INT NOT NULL REFERENCES ingredients(id),
  business_date DATE NOT NULL DEFAULT CURRENT_DATE,
  type          TEXT NOT NULL CHECK (type IN
                ('opening','purchase','usage_auto','usage_manual','void_reversal','adjustment')),
  qty           NUMERIC(14,4) NOT NULL,
  order_item_id BIGINT REFERENCES order_items(id) ON DELETE SET NULL, -- untuk usage_auto
  note          TEXT,
  created_by    INT REFERENCES users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ( (type IN ('purchase','opening','void_reversal') AND qty > 0)
       OR (type IN ('usage_auto','usage_manual') AND qty < 0)
       OR type = 'adjustment' )
);
CREATE INDEX ON stock_movements (outlet_id, ingredient_id, business_date);

-- ---------- Pemakaian otomatis dari penjualan -------------------------
CREATE OR REPLACE FUNCTION fn_auto_usage() RETURNS trigger AS $$
BEGIN
  INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, order_item_id)
  SELECT o.outlet_id, r.ingredient_id, o.business_date, 'usage_auto',
         -(r.qty_per_unit * NEW.qty), NEW.id
  FROM orders o JOIN recipes r ON r.menu_item_id = NEW.menu_item_id
  WHERE o.id = NEW.order_id;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_auto_usage AFTER INSERT ON order_items
FOR EACH ROW EXECUTE FUNCTION fn_auto_usage();

-- Transaksi di-void: kembalikan stok yang tadi terpotong otomatis
CREATE OR REPLACE FUNCTION fn_void_reversal() RETURNS trigger AS $$
BEGIN
  IF NEW.status = 'void' AND OLD.status <> 'void' THEN
    INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, order_item_id, note)
    SELECT sm.outlet_id, sm.ingredient_id, sm.business_date, 'void_reversal', -sm.qty, sm.order_item_id,
           'Void ' || NEW.order_no
    FROM stock_movements sm JOIN order_items oi ON oi.id = sm.order_item_id
    WHERE oi.order_id = NEW.id AND sm.type = 'usage_auto';
  END IF;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

CREATE TRIGGER trg_void_reversal AFTER UPDATE OF status ON orders
FOR EACH ROW EXECUTE FUNCTION fn_void_reversal();

-- ---------- View laporan ---------------------------------------------
-- Rekap kas harian (padanan bagian "Rekapitulasi Kas & Setoran" di Excel)
CREATE VIEW v_daily_summary AS
WITH s AS (
  SELECT o.outlet_id, o.business_date,
         COUNT(DISTINCT o.id)                                         AS transaksi,
         SUM(p.amount)                                                AS omzet_kotor,
         SUM(p.amount) FILTER (WHERE p.method = 'cash')               AS tunai,
         SUM(p.amount) FILTER (WHERE p.method <> 'cash')              AS non_tunai
  FROM orders o JOIN payments p ON p.order_id = o.id
  WHERE o.status = 'paid'
  GROUP BY 1,2
), e AS (
  SELECT outlet_id, business_date, SUM(amount) AS pengeluaran
  FROM expenses GROUP BY 1,2
)
SELECT COALESCE(s.outlet_id, e.outlet_id)         AS outlet_id,
       COALESCE(s.business_date, e.business_date) AS business_date,
       COALESCE(s.transaksi,0)   AS transaksi,
       COALESCE(s.omzet_kotor,0) AS omzet_kotor,
       COALESCE(s.tunai,0)       AS tunai,
       COALESCE(s.non_tunai,0)   AS non_tunai,
       COALESCE(e.pengeluaran,0) AS pengeluaran,
       COALESCE(s.omzet_kotor,0) - COALESCE(e.pengeluaran,0) AS setoran_bersih
FROM s FULL JOIN e USING (outlet_id, business_date);

-- Penjualan per menu per hari (sumber matriks menu x tanggal 1-31)
CREATE VIEW v_daily_item_sales AS
SELECT o.outlet_id, o.business_date, oi.menu_item_id, oi.item_name,
       SUM(oi.qty) AS qty, SUM(oi.subtotal) AS omzet
FROM order_items oi JOIN orders o ON o.id = oi.order_id
WHERE o.status = 'paid'
GROUP BY 1,2,3,4;

-- Sisa stok + status (AMAN / RESTOCK / HABIS)
CREATE VIEW v_stock_balance AS
SELECT i.id AS ingredient_id, o.id AS outlet_id, i.name, i.unit,
       COALESCE(SUM(sm.qty),0) AS sisa, i.min_stock,
       CASE WHEN COALESCE(SUM(sm.qty),0) <= 0           THEN 'HABIS'
            WHEN COALESCE(SUM(sm.qty),0) <= i.min_stock THEN 'RESTOCK'
            ELSE 'AMAN' END AS status
FROM ingredients i CROSS JOIN outlets o
LEFT JOIN stock_movements sm ON sm.ingredient_id = i.id AND sm.outlet_id = o.id
WHERE i.active
GROUP BY i.id, o.id;

-- Kontrol anti-bocor: tortilla terpakai vs kebab terjual (selisih normal = 0)
CREATE VIEW v_tortilla_audit AS
WITH used AS (
  SELECT sm.outlet_id, sm.business_date, -SUM(sm.qty) AS tortilla_terpakai
  FROM stock_movements sm JOIN ingredients i ON i.id = sm.ingredient_id
  WHERE i.code = 'TORTILLA'
    AND sm.type IN ('usage_auto','usage_manual','void_reversal')
  GROUP BY 1,2
), sold AS (
  SELECT o.outlet_id, o.business_date, SUM(oi.qty) AS kebab_terjual
  FROM order_items oi JOIN orders o ON o.id = oi.order_id
  JOIN menu_items m ON m.id = oi.menu_item_id
  WHERE o.status = 'paid' AND m.is_kebab
  GROUP BY 1,2
)
SELECT COALESCE(u.outlet_id, s.outlet_id)           AS outlet_id,
       COALESCE(u.business_date, s.business_date)   AS business_date,
       COALESCE(u.tortilla_terpakai,0)              AS tortilla_terpakai,
       COALESCE(s.kebab_terjual,0)                  AS kebab_terjual,
       COALESCE(u.tortilla_terpakai,0) - COALESCE(s.kebab_terjual,0) AS selisih
FROM used u FULL JOIN sold s USING (outlet_id, business_date);

-- ---------- Data awal (dari file laporan harian) ----------------------
INSERT INTO categories (name, sort_order) VALUES
 ('Kebab Sapi',1),('Kebab Ayam',2),('Jajanan & Cemilan',3),
 ('Croffle',4),('Topping',5),('Croffle Set',6);

INSERT INTO menu_items (category_id, name, unit, price, is_kebab)
SELECT c.id, v.name, v.unit, v.price, v.kebab
FROM (VALUES
 ('Kebab Sapi','Kebab Sapi Kentang','Porsi',15000,true),
 ('Kebab Sapi','Kebab Sapi Telur','Porsi',15000,true),
 ('Kebab Sapi','Kebab Sapi Sosis','Porsi',15000,true),
 ('Kebab Sapi','Kebab Sapi Ayam','Porsi',18000,true),
 ('Kebab Ayam','Kebab Ayam Kentang','Porsi',15000,true),
 ('Kebab Ayam','Kebab Ayam Telur','Porsi',15000,true),
 ('Kebab Ayam','Kebab Ayam Sosis','Porsi',15000,true),
 ('Jajanan & Cemilan','Risol Mayo','Pcs',5000,false),
 ('Jajanan & Cemilan','Sosis Solo','Pcs',5000,false),
 ('Jajanan & Cemilan','Risol Matcha','Pcs',4000,false),
 ('Jajanan & Cemilan','Risol Choco Cruncy','Pcs',4000,false),
 ('Jajanan & Cemilan','French Fries Cheese','Porsi',15000,false),
 ('Croffle','Croffle Original','Pcs',7000,false),
 ('Croffle','Croffle Brown Sugar','Pcs',7000,false),
 ('Topping','Topping Nutella','Porsi',2000,false),
 ('Topping','Topping Strawberry','Porsi',2000,false),
 ('Topping','Topping Choco Almond','Porsi',2000,false),
 ('Topping','Topping Tiramisu Oreo','Porsi',2000,false),
 ('Topping','Topping Red Velvet','Porsi',2000,false),
 ('Topping','Topping Choco Cheese','Porsi',2000,false),
 ('Topping','Topping Green Tea','Porsi',2000,false),
 ('Croffle Set','Mini Box (Isi 4 Croffle)','Box',35000,false),
 ('Croffle Set','Squad Box (Isi 6 Croffle)','Box',50000,false),
 ('Croffle Set','Jumbo Box (Isi 10 Croffle)','Box',80000,false)
) AS v(cat,name,unit,price,kebab) JOIN categories c ON c.name = v.cat;

INSERT INTO ingredients (code, name, unit, group_name) VALUES
 ('TORTILLA','Kulit Tortilla Kebab','Lembar','Shi Kebab'),
 (NULL,'Daging Kebab Sapi','Kg','Shi Kebab'),(NULL,'Daging Kebab Ayam','Kg','Shi Kebab'),
 (NULL,'Kentang Goreng / French Fries','Kg','Shi Kebab'),(NULL,'Telur Ayam','Butir','Shi Kebab'),
 (NULL,'Sosis Sapi','Pcs','Shi Kebab'),(NULL,'Sayur Selada / Lettuce','Kg','Shi Kebab'),
 (NULL,'Bawang Bombay & Mentimun','Kg','Shi Kebab'),(NULL,'Saus Sambal & Tomat','Pouch','Shi Kebab'),
 (NULL,'Mayones','Pouch','Shi Kebab'),(NULL,'Margarin / Mentega Panggang','Kg','Shi Kebab'),
 (NULL,'Risol Mayo (Frozen)','Pcs','Jajanan'),(NULL,'Sosis Solo (Frozen)','Pcs','Jajanan'),
 (NULL,'Risol Matcha','Pcs','Jajanan'),(NULL,'Risol Choco Cruncy','Pcs','Jajanan'),
 (NULL,'Bubuk / Saus Keju','Bungkus','Jajanan'),(NULL,'Minyak Goreng','Liter','Jajanan'),
 (NULL,'Dough Croissant Croffle','Pcs','Croffle'),(NULL,'Brown Sugar','Kg','Croffle'),
 (NULL,'Glaze / Selai Nutella','Kg / Jar','Croffle'),(NULL,'Glaze Strawberry','Kg / Jar','Croffle'),
 (NULL,'Glaze Choco Almond','Kg / Jar','Croffle'),(NULL,'Glaze Tiramisu (+Oreo)','Kg / Jar','Croffle'),
 (NULL,'Glaze Red Velvet','Kg / Jar','Croffle'),(NULL,'Glaze Choco Cheese','Kg / Jar','Croffle'),
 (NULL,'Glaze Green Tea','Kg / Jar','Croffle'),
 (NULL,'Kertas Bungkus / Kantong Kebab','Pcs','Kemasan'),(NULL,'Mini Box Croffle (4)','Pcs','Kemasan'),
 (NULL,'Squad Box Croffle (6)','Pcs','Kemasan'),(NULL,'Jumbo Box Croffle (10)','Pcs','Kemasan'),
 (NULL,'Kantong Plastik Kresek','Pak','Kemasan'),(NULL,'Gas LPG 3 Kg','Tabung','Kemasan');

-- Tabel recipes sengaja dikosongkan: isi sesuai takaran asli outlet, contoh:
-- INSERT INTO recipes
--   SELECT m.id, i.id, 1 FROM menu_items m, ingredients i
--   WHERE m.name = 'Kebab Sapi Kentang' AND i.code = 'TORTILLA';
