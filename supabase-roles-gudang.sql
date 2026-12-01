-- =====================================================================
-- MIGRASI SUPABASE: ROLE AKSES TERPISAH (KASIR vs OWNER) & STOK GUDANG
-- Jalankan script ini di Supabase Dashboard -> SQL Editor -> New Query
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- 1. TABEL ROLE USER (PENGHUBUNG AUTH.USERS -> KASIR / OWNER)
CREATE TABLE IF NOT EXISTS user_roles (
  user_id    UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email      TEXT NOT NULL UNIQUE,
  full_name  TEXT DEFAULT '',
  role       TEXT NOT NULL CHECK (role IN ('owner', 'cashier')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. KOLOM STOK GUDANG PADA MASTER BAHAN BAKU
ALTER TABLE ingredients
  ADD COLUMN IF NOT EXISTS warehouse_initial NUMERIC(12,3) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS warehouse_min     NUMERIC(12,3) NOT NULL DEFAULT 0;

-- Isi default stok awal gudang jika masih 0 (opsional, bisa diubah dari tab Stok Gudang)
UPDATE ingredients
SET warehouse_initial = CASE WHEN warehouse_initial = 0 THEN initial_stock * 2 ELSE warehouse_initial END,
    warehouse_min     = CASE WHEN warehouse_min = 0 THEN min_stock * 2 ELSE warehouse_min END;

-- 3. BUKU BESAR PERGERAKAN STOK GUDANG
-- qty positif = belanja masuk gudang / penyesuaian tambah
-- qty negatif = kirim ke outlet / penyesuaian kurang
CREATE TABLE IF NOT EXISTS warehouse_movements (
  id            BIGSERIAL PRIMARY KEY,
  ingredient_id INT NOT NULL REFERENCES ingredients(id) ON DELETE CASCADE,
  outlet_id     INT NOT NULL DEFAULT 1 REFERENCES outlets(id),
  business_date DATE NOT NULL DEFAULT CURRENT_DATE,
  type          TEXT NOT NULL CHECK (type IN ('purchase', 'transfer_to_outlet', 'adjustment')),
  qty           NUMERIC(14,4) NOT NULL,
  note          TEXT,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (
    (type = 'purchase' AND qty > 0) OR
    (type = 'transfer_to_outlet' AND qty < 0) OR
    type = 'adjustment'
  )
);
CREATE INDEX IF NOT EXISTS idx_wh_mov_main ON warehouse_movements (ingredient_id, business_date);

-- Hubungkan stock_movements ke warehouse_movements agar saat mutasi dihapus, kiriman di outlet ikut terhapus otomatis (anti stok hantu)
ALTER TABLE stock_movements
  ADD COLUMN IF NOT EXISTS warehouse_movement_id BIGINT REFERENCES warehouse_movements(id) ON DELETE CASCADE;

-- 4. TRIGGER OTOMATIS: KIRIM DARI GUDANG -> OTOMATIS MASUK KE STOK OUTLET
CREATE OR REPLACE FUNCTION fn_warehouse_transfer_to_outlet() RETURNS trigger AS $$
BEGIN
  IF NEW.type = 'transfer_to_outlet' AND NEW.qty < 0 THEN
    INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, note, warehouse_movement_id)
    VALUES (
      NEW.outlet_id,
      NEW.ingredient_id,
      NEW.business_date,
      'purchase',
      ABS(NEW.qty),
      COALESCE(NULLIF(NEW.note, ''), 'Kiriman dari Gudang'),
      NEW.id
    );
  END IF;
  RETURN NEW;
END $$ LANGUAGE plpgsql SECURITY DEFINER;

DROP TRIGGER IF EXISTS trg_wh_transfer ON warehouse_movements;
CREATE TRIGGER trg_wh_transfer
AFTER INSERT ON warehouse_movements
FOR EACH ROW EXECUTE FUNCTION fn_warehouse_transfer_to_outlet();

-- 5. VIEW SALDO STOK GUDANG
CREATE OR REPLACE VIEW v_warehouse_balance AS
SELECT
  i.id AS ingredient_id,
  i.name,
  i.unit,
  i.warehouse_initial,
  i.warehouse_min,
  i.warehouse_initial + COALESCE(SUM(wm.qty), 0) AS sisa_gudang,
  CASE
    WHEN (i.warehouse_initial + COALESCE(SUM(wm.qty), 0)) <= 0 THEN 'HABIS'
    WHEN (i.warehouse_initial + COALESCE(SUM(wm.qty), 0)) <= i.warehouse_min THEN 'RESTOCK'
    ELSE 'AMAN'
  END AS status
FROM ingredients i
LEFT JOIN warehouse_movements wm ON wm.ingredient_id = i.id
WHERE i.active
GROUP BY i.id;

-- 6. RLS & HAK AKSES UNTUK USER LOGIN (AUTHENTICATED)
ALTER TABLE user_roles ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "pos_auth_only" ON user_roles;
CREATE POLICY "pos_auth_only" ON user_roles FOR ALL TO authenticated USING (true) WITH CHECK (true);

ALTER TABLE warehouse_movements ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "pos_auth_only" ON warehouse_movements;
CREATE POLICY "pos_auth_only" ON warehouse_movements FOR ALL TO authenticated USING (true) WITH CHECK (true);

GRANT ALL ON user_roles, warehouse_movements, v_warehouse_balance TO authenticated;
GRANT ALL ON SEQUENCE warehouse_movements_id_seq TO authenticated;

-- 7. BUAT AKUN OWNER CONTOH & DAFTARKAN ROLE KASIR + OWNER
DO $$
DECLARE
  v_owner_id UUID := gen_random_uuid();
  v_owner_email TEXT := 'owner@shikebab.id';
  v_owner_pass  TEXT := 'OwnerShi2026!';
  v_kasir_id UUID;
BEGIN
  -- Buat akun Owner jika belum ada
  IF NOT EXISTS (SELECT 1 FROM auth.users WHERE email = v_owner_email) THEN
    INSERT INTO auth.users (
      instance_id, id, aud, role, email, encrypted_password,
      email_confirmed_at, raw_app_meta_data, raw_user_meta_data,
      created_at, updated_at,
      confirmation_token, email_change, email_change_token_new, recovery_token
    ) VALUES (
      '00000000-0000-0000-0000-000000000000',
      v_owner_id, 'authenticated', 'authenticated', v_owner_email,
      crypt(v_owner_pass, gen_salt('bf')), now(),
      '{"provider":"email","providers":["email"]}'::jsonb, '{}'::jsonb,
      now(), now(), '', '', '', ''
    );

    INSERT INTO auth.identities (
      id, user_id, provider_id, identity_data, provider, last_sign_in_at, created_at, updated_at
    ) VALUES (
      gen_random_uuid(), v_owner_id, v_owner_id::text,
      jsonb_build_object('sub', v_owner_id::text, 'email', v_owner_email),
      'email', now(), now(), now()
    );
  ELSE
    SELECT id INTO v_owner_id FROM auth.users WHERE email = v_owner_email LIMIT 1;
  END IF;

  -- Daftarkan role Owner
  INSERT INTO user_roles (user_id, email, full_name, role)
  VALUES (v_owner_id, v_owner_email, 'Owner Shi Kebab', 'owner')
  ON CONFLICT (user_id) DO UPDATE SET role = 'owner';

  -- Daftarkan role Kasir untuk kasir1@shikebab.id (jika sudah dibuat sebelumnya)
  SELECT id INTO v_kasir_id FROM auth.users WHERE email = 'kasir1@shikebab.id' LIMIT 1;
  IF v_kasir_id IS NOT NULL THEN
    INSERT INTO user_roles (user_id, email, full_name, role)
    VALUES (v_kasir_id, 'kasir1@shikebab.id', 'Kasir 1', 'cashier')
    ON CONFLICT (user_id) DO UPDATE SET role = 'cashier';
  END IF;
END $$;
