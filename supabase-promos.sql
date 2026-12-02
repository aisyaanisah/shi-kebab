-- =====================================================================
-- FITUR KODE PROMO / VOUCHER OWNER & QR SELF-ORDER PEMBELI
-- Jalankan 1x di Supabase Dashboard -> SQL Editor -> New Query
-- =====================================================================

-- 1. Tabel Kode Promo
CREATE TABLE IF NOT EXISTS promos (
  id           BIGSERIAL PRIMARY KEY,
  code         TEXT NOT NULL UNIQUE,
  title        TEXT NOT NULL DEFAULT '',
  disc_type    TEXT NOT NULL DEFAULT 'pct' CHECK (disc_type IN ('pct','rp')),
  disc_value   NUMERIC(12,0) NOT NULL DEFAULT 0 CHECK (disc_value > 0),
  min_order    NUMERIC(12,0) NOT NULL DEFAULT 0 CHECK (min_order >= 0),
  active       BOOLEAN NOT NULL DEFAULT true,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- 2. Kolom promo & diskon pada pending_orders (order dari QR pembeli)
ALTER TABLE pending_orders
ADD COLUMN IF NOT EXISTS promo_code TEXT NOT NULL DEFAULT '';

ALTER TABLE pending_orders
ADD COLUMN IF NOT EXISTS discount_amount NUMERIC(12,0) NOT NULL DEFAULT 0;

-- 3. RLS aman: pembeli (anon) hanya bisa baca promo aktif; owner/kasir (authenticated) akses penuh
ALTER TABLE promos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS anon_read_promos ON promos;
CREATE POLICY anon_read_promos ON promos FOR SELECT TO anon USING (active = true);

DROP POLICY IF EXISTS auth_all_promos ON promos;
CREATE POLICY auth_all_promos ON promos FOR ALL TO authenticated USING (true) WITH CHECK (true);
