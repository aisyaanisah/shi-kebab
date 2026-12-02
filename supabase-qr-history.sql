-- =====================================================================
-- UPGRADE QR PEMBELI: METODE PEMBAYARAN, HISTORY PESANAN, & UBAH MENU
-- Jalankan 1x di Supabase Dashboard -> SQL Editor -> New Query
-- =====================================================================

-- 1. Tambah kolom metode pembayaran pilihan pembeli pada pending_orders
ALTER TABLE pending_orders
ADD COLUMN IF NOT EXISTS payment_method TEXT NOT NULL DEFAULT 'cash';

-- 2. Beri izin SELECT & UPDATE terbatas untuk pembeli (anon) pada pending_orders
GRANT SELECT, UPDATE ON TABLE pending_orders TO anon;

DROP POLICY IF EXISTS anon_read_pending_orders ON pending_orders;
CREATE POLICY anon_read_pending_orders ON pending_orders
  FOR SELECT TO anon USING (true);

-- Pembeli hanya boleh mengubah / membatalkan pesanan selama status masih 'pending'
DROP POLICY IF EXISTS anon_update_pending_orders ON pending_orders;
CREATE POLICY anon_update_pending_orders ON pending_orders
  FOR UPDATE TO anon
  USING (status = 'pending')
  WITH CHECK (status IN ('pending', 'cancelled'));
