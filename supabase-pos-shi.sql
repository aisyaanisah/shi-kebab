-- =====================================================================
-- SKEMA DATABASE SUPABASE — POS SHI KEBAB & SHI CROFFLE
-- Jalankan seluruh script ini di Supabase Dashboard -> SQL Editor -> New Query
-- Cakupan: Master menu & bahan, resep otomatis, kasir & pembayaran,
--          pengeluaran, buku besar stok, audit anti-bocor tortilla,
--          view laporan, RPC transaksi atomik, dan RLS policy.
-- =====================================================================

-- 1. MASTER DATA
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS outlets (
  id             SERIAL PRIMARY KEY,
  name           TEXT NOT NULL,
  address        TEXT DEFAULT '',
  pic_name       TEXT DEFAULT '',
  receipt_footer TEXT DEFAULT 'Terima kasih sudah jajan di Shi Kebab & Shi Croffle! Sampai jumpa lagi.',
  stock_mode     TEXT NOT NULL DEFAULT 'auto' CHECK (stock_mode IN ('auto','manual')),
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS users (
  id        SERIAL PRIMARY KEY,
  outlet_id INT NOT NULL REFERENCES outlets(id) ON DELETE CASCADE,
  name      TEXT NOT NULL,
  role      TEXT NOT NULL CHECK (role IN ('owner','manager','cashier')),
  pin_hash  TEXT NOT NULL,
  active    BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS categories (
  id         SERIAL PRIMARY KEY,
  name       TEXT NOT NULL UNIQUE,
  sort_order INT NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS menu_items (
  id          SERIAL PRIMARY KEY,
  category_id INT NOT NULL REFERENCES categories(id),
  name        TEXT NOT NULL UNIQUE,
  unit        TEXT NOT NULL DEFAULT 'Porsi',
  price       NUMERIC(12,0) NOT NULL CHECK (price >= 0),
  is_kebab    BOOLEAN NOT NULL DEFAULT false,
  active      BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS ingredients (
  id            SERIAL PRIMARY KEY,
  code          TEXT UNIQUE,                          -- mis. 'TORTILLA' untuk audit anti-bocor
  name          TEXT NOT NULL UNIQUE,
  unit          TEXT NOT NULL,                        -- Kg, Pcs, Lembar, Pouch, dll
  group_name    TEXT,                                 -- Shi Kebab / Jajanan / Croffle / Kemasan
  initial_stock NUMERIC(12,3) NOT NULL DEFAULT 0,     -- stok awal default
  default_in    NUMERIC(12,3) NOT NULL DEFAULT 0,     -- estimasi stok masuk default
  min_stock     NUMERIC(12,3) NOT NULL DEFAULT 0,     -- batas status RESTOCK
  active        BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE IF NOT EXISTS recipes (
  menu_item_id  INT NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
  ingredient_id INT NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  qty_per_unit  NUMERIC(12,4) NOT NULL CHECK (qty_per_unit > 0),
  PRIMARY KEY (menu_item_id, ingredient_id)
);

-- 2. TRANSAKSI PENJUALAN
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS orders (
  id                    BIGSERIAL PRIMARY KEY,
  outlet_id             INT NOT NULL REFERENCES outlets(id),
  order_no              TEXT NOT NULL,                -- mis. 20261201-001
  cashier_id            INT REFERENCES users(id),
  cashier_name          TEXT DEFAULT '',
  business_date         DATE NOT NULL DEFAULT CURRENT_DATE,
  status                TEXT NOT NULL DEFAULT 'paid' CHECK (status IN ('paid','void')),
  total                 NUMERIC(12,0) NOT NULL DEFAULT 0,
  created_at            TIMESTAMPTZ NOT NULL DEFAULT now(),
  voided_at             TIMESTAMPTZ,
  void_reason           TEXT,
  receipt_printed_count INT NOT NULL DEFAULT 0,
  UNIQUE (outlet_id, order_no)
);
CREATE INDEX IF NOT EXISTS idx_orders_outlet_date ON orders (outlet_id, business_date);

CREATE TABLE IF NOT EXISTS order_items (
  id           BIGSERIAL PRIMARY KEY,
  order_id     BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  menu_item_id INT NOT NULL REFERENCES menu_items(id),
  item_name    TEXT NOT NULL,
  qty          INT NOT NULL CHECK (qty > 0),
  unit_price   NUMERIC(12,0) NOT NULL,
  subtotal     NUMERIC(12,0) GENERATED ALWAYS AS (qty * unit_price) STORED
);
CREATE INDEX IF NOT EXISTS idx_order_items_order ON order_items (order_id);
CREATE INDEX IF NOT EXISTS idx_order_items_menu  ON order_items (menu_item_id);

CREATE TABLE IF NOT EXISTS payments (
  id            BIGSERIAL PRIMARY KEY,
  order_id      BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  method        TEXT NOT NULL CHECK (method IN ('cash','qris','grabfood','gofood','shopeefood')),
  amount        NUMERIC(12,0) NOT NULL CHECK (amount >= 0),
  cash_received NUMERIC(12,0),
  change_given  NUMERIC(12,0)
);
CREATE INDEX IF NOT EXISTS idx_payments_order ON payments (order_id);

-- 3. KAS & PENGELUARAN
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS expenses (
  id            BIGSERIAL PRIMARY KEY,
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  business_date DATE NOT NULL DEFAULT CURRENT_DATE,
  description   TEXT NOT NULL,
  amount        NUMERIC(12,0) NOT NULL CHECK (amount > 0),
  created_by    INT REFERENCES users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_expenses_outlet_date ON expenses (outlet_id, business_date);

CREATE TABLE IF NOT EXISTS daily_closings (
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  business_date DATE NOT NULL,
  cash_counted  NUMERIC(12,0),
  note          TEXT,
  closed_by     INT REFERENCES users(id),
  closed_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (outlet_id, business_date)
);

-- 4. BUKU BESAR STOK
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS stock_movements (
  id            BIGSERIAL PRIMARY KEY,
  outlet_id     INT NOT NULL REFERENCES outlets(id),
  ingredient_id INT NOT NULL REFERENCES ingredients(id),
  business_date DATE NOT NULL DEFAULT CURRENT_DATE,
  type          TEXT NOT NULL CHECK (type IN
                ('opening','purchase','usage_auto','usage_manual','void_reversal','adjustment')),
  qty           NUMERIC(14,4) NOT NULL,
  order_item_id BIGINT REFERENCES order_items(id) ON DELETE SET NULL,
  note          TEXT,
  created_by    INT REFERENCES users(id),
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ( (type IN ('purchase','opening','void_reversal') AND qty > 0)
       OR (type IN ('usage_auto','usage_manual') AND qty < 0)
       OR type = 'adjustment' )
);
CREATE INDEX IF NOT EXISTS idx_stock_mov_main ON stock_movements (outlet_id, ingredient_id, business_date);

-- 5. TRIGGER OTOMATIS PEMAKAIAN RESEP & VOID REVERSAL
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_auto_usage() RETURNS trigger AS $$
BEGIN
  INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, order_item_id)
  SELECT o.outlet_id, r.ingredient_id, o.business_date, 'usage_auto',
         -(r.qty_per_unit * NEW.qty), NEW.id
  FROM orders o
  JOIN recipes r ON r.menu_item_id = NEW.menu_item_id
  WHERE o.id = NEW.order_id;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_auto_usage ON order_items;
CREATE TRIGGER trg_auto_usage
AFTER INSERT ON order_items
FOR EACH ROW EXECUTE FUNCTION fn_auto_usage();

CREATE OR REPLACE FUNCTION fn_void_reversal() RETURNS trigger AS $$
BEGIN
  IF NEW.status = 'void' AND OLD.status <> 'void' THEN
    INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, order_item_id, note)
    SELECT sm.outlet_id, sm.ingredient_id, sm.business_date, 'void_reversal', -sm.qty, sm.order_item_id,
           'Void ' || NEW.order_no
    FROM stock_movements sm
    JOIN order_items oi ON oi.id = sm.order_item_id
    WHERE oi.order_id = NEW.id AND sm.type = 'usage_auto';
  END IF;
  RETURN NEW;
END $$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_void_reversal ON orders;
CREATE TRIGGER trg_void_reversal
AFTER UPDATE OF status ON orders
FOR EACH ROW EXECUTE FUNCTION fn_void_reversal();

-- 6. RPC TRANSAKSI ATOMIK (DIPANGGIL DARI APLIKASI POS)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION create_pos_order(
  p_outlet_id     INT,
  p_order_no      TEXT,
  p_business_date DATE,
  p_cashier_name  TEXT,
  p_method        TEXT,
  p_total         NUMERIC,
  p_cash_received NUMERIC,
  p_change_given  NUMERIC,
  p_items         JSONB
) RETURNS BIGINT AS $$
DECLARE
  v_order_id BIGINT;
  v_item     JSONB;
  v_menu_id  INT;
BEGIN
  INSERT INTO orders (outlet_id, order_no, business_date, cashier_name, status, total)
  VALUES (p_outlet_id, p_order_no, p_business_date, COALESCE(p_cashier_name, ''), 'paid', p_total)
  RETURNING id INTO v_order_id;

  INSERT INTO payments (order_id, method, amount, cash_received, change_given)
  VALUES (v_order_id, p_method, p_total, p_cash_received, p_change_given);

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    SELECT id INTO v_menu_id FROM menu_items WHERE name = v_item->>'name' LIMIT 1;
    IF v_menu_id IS NOT NULL THEN
      INSERT INTO order_items (order_id, menu_item_id, item_name, qty, unit_price)
      VALUES (
        v_order_id,
        v_menu_id,
        v_item->>'name',
        (v_item->>'qty')::INT,
        (v_item->>'price')::NUMERIC
      );
    END IF;
  END LOOP;

  RETURN v_order_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;

-- 7. VIEW LAPORAN
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW v_daily_summary AS
WITH s AS (
  SELECT o.outlet_id, o.business_date,
         COUNT(DISTINCT o.id)                            AS transaksi,
         SUM(p.amount)                                   AS omzet_kotor,
         SUM(p.amount) FILTER (WHERE p.method = 'cash')  AS tunai,
         SUM(p.amount) FILTER (WHERE p.method <> 'cash') AS non_tunai
  FROM orders o JOIN payments p ON p.order_id = o.id
  WHERE o.status = 'paid'
  GROUP BY 1,2
), e AS (
  SELECT outlet_id, business_date, SUM(amount) AS pengeluaran
  FROM expenses GROUP BY 1,2
)
SELECT COALESCE(s.outlet_id, e.outlet_id)         AS outlet_id,
       COALESCE(s.business_date, e.business_date) AS business_date,
       COALESCE(s.transaksi, 0)                   AS transaksi,
       COALESCE(s.omzet_kotor, 0)                 AS omzet_kotor,
       COALESCE(s.tunai, 0)                       AS tunai,
       COALESCE(s.non_tunai, 0)                   AS non_tunai,
       COALESCE(e.pengeluaran, 0)                 AS pengeluaran,
       COALESCE(s.omzet_kotor, 0) - COALESCE(e.pengeluaran, 0) AS setoran_bersih
FROM s FULL JOIN e USING (outlet_id, business_date);

CREATE OR REPLACE VIEW v_daily_item_sales AS
SELECT o.outlet_id, o.business_date, oi.menu_item_id, oi.item_name,
       SUM(oi.qty) AS qty, SUM(oi.subtotal) AS omzet
FROM order_items oi JOIN orders o ON o.id = oi.order_id
WHERE o.status = 'paid'
GROUP BY 1,2,3,4;

CREATE OR REPLACE VIEW v_stock_balance AS
SELECT i.id AS ingredient_id, o.id AS outlet_id, i.name, i.unit, i.group_name,
       i.initial_stock + i.default_in + COALESCE(SUM(sm.qty), 0) AS sisa,
       i.min_stock,
       CASE WHEN (i.initial_stock + i.default_in + COALESCE(SUM(sm.qty), 0)) <= 0           THEN 'HABIS'
            WHEN (i.initial_stock + i.default_in + COALESCE(SUM(sm.qty), 0)) <= i.min_stock THEN 'RESTOCK'
            ELSE 'AMAN' END AS status
FROM ingredients i CROSS JOIN outlets o
LEFT JOIN stock_movements sm ON sm.ingredient_id = i.id AND sm.outlet_id = o.id
WHERE i.active
GROUP BY i.id, o.id;

CREATE OR REPLACE VIEW v_tortilla_audit AS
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
       COALESCE(u.tortilla_terpakai, 0)             AS tortilla_terpakai,
       COALESCE(s.kebab_terjual, 0)                 AS kebab_terjual,
       COALESCE(u.tortilla_terpakai, 0) - COALESCE(s.kebab_terjual, 0) AS selisih
FROM used u FULL JOIN sold s USING (outlet_id, business_date);

-- 8. DATA AWAL (SEED)
-- ---------------------------------------------------------------------
INSERT INTO outlets (id, name, address, pic_name, receipt_footer)
VALUES (1, 'Shi Kebab & Shi Croffle', 'Outlet Pusat', '', 'Terima kasih sudah jajan di Shi Kebab & Shi Croffle! Sampai jumpa lagi.')
ON CONFLICT (id) DO NOTHING;

SELECT setval(pg_get_serial_sequence('outlets', 'id'), COALESCE((SELECT MAX(id) FROM outlets), 1));

INSERT INTO categories (name, sort_order) VALUES
 ('Kebab Sapi',1),('Kebab Ayam',2),('Jajanan & Cemilan',3),
 ('Croffle',4),('Topping',5),('Croffle Set',6)
ON CONFLICT (name) DO NOTHING;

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
) AS v(cat,name,unit,price,kebab)
JOIN categories c ON c.name = v.cat
ON CONFLICT (name) DO NOTHING;

INSERT INTO ingredients (code, name, unit, group_name, initial_stock, default_in, min_stock) VALUES
 ('TORTILLA','Kulit Tortilla Kebab','Lembar','Shi Kebab',500,300,160),
 (NULL,'Daging Kebab Sapi','Kg','Shi Kebab',30,20,10),
 (NULL,'Daging Kebab Ayam','Kg','Shi Kebab',20,15,7),
 (NULL,'Kentang Goreng / French Fries','Kg','Shi Kebab',25,20,9),
 (NULL,'Telur Ayam','Butir','Shi Kebab',150,100,50),
 (NULL,'Sosis Sapi','Pcs','Shi Kebab',100,80,36),
 (NULL,'Sayur Selada / Lettuce','Kg','Shi Kebab',10,15,5),
 (NULL,'Bawang Bombay & Mentimun','Kg','Shi Kebab',8,10,4),
 (NULL,'Saus Sambal & Tomat','Pouch','Shi Kebab',15,10,5),
 (NULL,'Mayones','Pouch','Shi Kebab',15,10,5),
 (NULL,'Margarin / Mentega Panggang','Kg','Shi Kebab',6,5,2),
 (NULL,'Risol Mayo (Frozen)','Pcs','Jajanan',100,80,36),
 (NULL,'Sosis Solo (Frozen)','Pcs','Jajanan',80,60,28),
 (NULL,'Risol Matcha','Pcs','Jajanan',80,60,28),
 (NULL,'Risol Choco Cruncy','Pcs','Jajanan',80,60,28),
 (NULL,'Bubuk / Saus Keju','Bungkus','Jajanan',10,8,4),
 (NULL,'Minyak Goreng','Liter','Jajanan',20,20,8),
 (NULL,'Dough Croissant Croffle','Pcs','Croffle',300,250,110),
 (NULL,'Brown Sugar','Kg','Croffle',5,5,2),
 (NULL,'Glaze / Selai Nutella','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Strawberry','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Choco Almond','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Tiramisu (+Oreo)','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Red Velvet','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Choco Cheese','Kg / Jar','Croffle',3,3,1),
 (NULL,'Glaze Green Tea','Kg / Jar','Croffle',3,3,1),
 (NULL,'Kertas Bungkus / Kantong Kebab','Pcs','Kemasan',500,400,180),
 (NULL,'Mini Box Croffle (4)','Pcs','Kemasan',80,60,28),
 (NULL,'Squad Box Croffle (6)','Pcs','Kemasan',60,50,22),
 (NULL,'Jumbo Box Croffle (10)','Pcs','Kemasan',40,30,14),
 (NULL,'Kantong Plastik Kresek','Pak','Kemasan',15,10,5),
 (NULL,'Gas LPG 3 Kg','Tabung','Kemasan',6,8,3)
ON CONFLICT (name) DO NOTHING;

-- Seed resep bawaan (bisa diubah langsung dari tab Stok -> Resep Otomatis)
INSERT INTO recipes (menu_item_id, ingredient_id, qty_per_unit)
SELECT m.id, i.id, v.qty
FROM (VALUES
  -- Kebab dasar: tortilla + sayur + saus + mayones + margarin + kertas bungkus
  ('Kebab Sapi Kentang','Kulit Tortilla Kebab',1.0),('Kebab Sapi Kentang','Daging Kebab Sapi',0.08),('Kebab Sapi Kentang','Kentang Goreng / French Fries',0.05),('Kebab Sapi Kentang','Sayur Selada / Lettuce',0.01),('Kebab Sapi Kentang','Bawang Bombay & Mentimun',0.01),('Kebab Sapi Kentang','Saus Sambal & Tomat',0.02),('Kebab Sapi Kentang','Mayones',0.02),('Kebab Sapi Kentang','Margarin / Mentega Panggang',0.005),('Kebab Sapi Kentang','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Sapi Telur','Kulit Tortilla Kebab',1.0),('Kebab Sapi Telur','Daging Kebab Sapi',0.08),('Kebab Sapi Telur','Telur Ayam',1.0),('Kebab Sapi Telur','Sayur Selada / Lettuce',0.01),('Kebab Sapi Telur','Bawang Bombay & Mentimun',0.01),('Kebab Sapi Telur','Saus Sambal & Tomat',0.02),('Kebab Sapi Telur','Mayones',0.02),('Kebab Sapi Telur','Margarin / Mentega Panggang',0.005),('Kebab Sapi Telur','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Sapi Sosis','Kulit Tortilla Kebab',1.0),('Kebab Sapi Sosis','Daging Kebab Sapi',0.08),('Kebab Sapi Sosis','Sosis Sapi',1.0),('Kebab Sapi Sosis','Sayur Selada / Lettuce',0.01),('Kebab Sapi Sosis','Bawang Bombay & Mentimun',0.01),('Kebab Sapi Sosis','Saus Sambal & Tomat',0.02),('Kebab Sapi Sosis','Mayones',0.02),('Kebab Sapi Sosis','Margarin / Mentega Panggang',0.005),('Kebab Sapi Sosis','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Sapi Ayam','Kulit Tortilla Kebab',1.0),('Kebab Sapi Ayam','Daging Kebab Sapi',0.06),('Kebab Sapi Ayam','Daging Kebab Ayam',0.04),('Kebab Sapi Ayam','Sayur Selada / Lettuce',0.01),('Kebab Sapi Ayam','Bawang Bombay & Mentimun',0.01),('Kebab Sapi Ayam','Saus Sambal & Tomat',0.02),('Kebab Sapi Ayam','Mayones',0.02),('Kebab Sapi Ayam','Margarin / Mentega Panggang',0.005),('Kebab Sapi Ayam','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Ayam Kentang','Kulit Tortilla Kebab',1.0),('Kebab Ayam Kentang','Daging Kebab Ayam',0.08),('Kebab Ayam Kentang','Kentang Goreng / French Fries',0.05),('Kebab Ayam Kentang','Sayur Selada / Lettuce',0.01),('Kebab Ayam Kentang','Bawang Bombay & Mentimun',0.01),('Kebab Ayam Kentang','Saus Sambal & Tomat',0.02),('Kebab Ayam Kentang','Mayones',0.02),('Kebab Ayam Kentang','Margarin / Mentega Panggang',0.005),('Kebab Ayam Kentang','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Ayam Telur','Kulit Tortilla Kebab',1.0),('Kebab Ayam Telur','Daging Kebab Ayam',0.08),('Kebab Ayam Telur','Telur Ayam',1.0),('Kebab Ayam Telur','Sayur Selada / Lettuce',0.01),('Kebab Ayam Telur','Bawang Bombay & Mentimun',0.01),('Kebab Ayam Telur','Saus Sambal & Tomat',0.02),('Kebab Ayam Telur','Mayones',0.02),('Kebab Ayam Telur','Margarin / Mentega Panggang',0.005),('Kebab Ayam Telur','Kertas Bungkus / Kantong Kebab',1.0),
  ('Kebab Ayam Sosis','Kulit Tortilla Kebab',1.0),('Kebab Ayam Sosis','Daging Kebab Ayam',0.08),('Kebab Ayam Sosis','Sosis Sapi',1.0),('Kebab Ayam Sosis','Sayur Selada / Lettuce',0.01),('Kebab Ayam Sosis','Bawang Bombay & Mentimun',0.01),('Kebab Ayam Sosis','Saus Sambal & Tomat',0.02),('Kebab Ayam Sosis','Mayones',0.02),('Kebab Ayam Sosis','Margarin / Mentega Panggang',0.005),('Kebab Ayam Sosis','Kertas Bungkus / Kantong Kebab',1.0),
  -- Jajanan
  ('Risol Mayo','Risol Mayo (Frozen)',1.0),('Risol Mayo','Minyak Goreng',0.02),
  ('Sosis Solo','Sosis Solo (Frozen)',1.0),('Sosis Solo','Minyak Goreng',0.02),
  ('Risol Matcha','Risol Matcha',1.0),('Risol Matcha','Minyak Goreng',0.02),
  ('Risol Choco Cruncy','Risol Choco Cruncy',1.0),('Risol Choco Cruncy','Minyak Goreng',0.02),
  ('French Fries Cheese','Kentang Goreng / French Fries',0.2),('French Fries Cheese','Bubuk / Saus Keju',0.1),('French Fries Cheese','Minyak Goreng',0.05),
  -- Croffle, Topping & Box
  ('Croffle Original','Dough Croissant Croffle',1.0),
  ('Croffle Brown Sugar','Dough Croissant Croffle',1.0),('Croffle Brown Sugar','Brown Sugar',0.01),
  ('Topping Nutella','Glaze / Selai Nutella',0.01),
  ('Topping Strawberry','Glaze Strawberry',0.01),
  ('Topping Choco Almond','Glaze Choco Almond',0.01),
  ('Topping Tiramisu Oreo','Glaze Tiramisu (+Oreo)',0.01),
  ('Topping Red Velvet','Glaze Red Velvet',0.01),
  ('Topping Choco Cheese','Glaze Choco Cheese',0.01),
  ('Topping Green Tea','Glaze Green Tea',0.01),
  ('Mini Box (Isi 4 Croffle)','Dough Croissant Croffle',4.0),('Mini Box (Isi 4 Croffle)','Mini Box Croffle (4)',1.0),
  ('Squad Box (Isi 6 Croffle)','Dough Croissant Croffle',6.0),('Squad Box (Isi 6 Croffle)','Squad Box Croffle (6)',1.0),
  ('Jumbo Box (Isi 10 Croffle)','Dough Croissant Croffle',10.0),('Jumbo Box (Isi 10 Croffle)','Jumbo Box Croffle (10)',1.0)
) AS v(menu_name, ing_name, qty)
JOIN menu_items m ON m.name = v.menu_name
JOIN ingredients i ON i.name = v.ing_name
ON CONFLICT (menu_item_id, ingredient_id) DO NOTHING;

-- 9. ROW LEVEL SECURITY (RLS) UNTUK SUPABASE CLIENT
-- ---------------------------------------------------------------------
-- Catatan: Policy di bawah membuka akses untuk anon/authenticated agar
-- aplikasi POS HTML dapat langsung terhubung menggunakan Project URL & Anon Key.
-- Untuk produksi multi-cabang dengan login akun Supabase Auth, ganti
-- "USING (true)" dengan "TO authenticated USING (true)".

DO $$
DECLARE
  t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'outlets','users','categories','menu_items','ingredients',
    'recipes','orders','order_items','payments','expenses',
    'daily_closings','stock_movements'
  ]
  LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY;', t);
    EXECUTE format('DROP POLICY IF EXISTS "pos_full_access" ON %I;', t);
    EXECUTE format('CREATE POLICY "pos_full_access" ON %I FOR ALL TO anon, authenticated USING (true) WITH CHECK (true);', t);
  END LOOP;
END $$;

GRANT USAGE ON SCHEMA public TO anon, authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO anon, authenticated;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO anon, authenticated;
GRANT EXECUTE ON FUNCTION create_pos_order(INT,TEXT,DATE,TEXT,TEXT,NUMERIC,NUMERIC,NUMERIC,JSONB) TO anon, authenticated;
