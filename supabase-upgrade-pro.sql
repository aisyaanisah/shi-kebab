-- =====================================================================
-- UPGRADE PRO POS SHI KEBAB
-- Fitur: HPP (unit_cost), Diskon & Catatan Pesanan, Tutup Shift (Cash Opname),
--        dan Multi-Cabang (outlets).
-- Jalankan 1x di Supabase Dashboard -> SQL Editor -> New Query
-- =====================================================================

-- 1. HPP: Harga beli per satuan bahan baku
ALTER TABLE ingredients
ADD COLUMN IF NOT EXISTS unit_cost NUMERIC(12,0) NOT NULL DEFAULT 0;

-- 2. Diskon & Catatan Pesanan pada tabel orders
ALTER TABLE orders
ADD COLUMN IF NOT EXISTS discount_amount NUMERIC(12,0) NOT NULL DEFAULT 0;

ALTER TABLE orders
ADD COLUMN IF NOT EXISTS order_note TEXT NOT NULL DEFAULT '';

-- 3. Tutup Shift & Cash Opname pada daily_closings
ALTER TABLE daily_closings
ADD COLUMN IF NOT EXISTS opening_cash NUMERIC(12,0) NOT NULL DEFAULT 0;

ALTER TABLE daily_closings
ADD COLUMN IF NOT EXISTS cash_diff NUMERIC(12,0);

ALTER TABLE daily_closings
ADD COLUMN IF NOT EXISTS closed_by_name TEXT NOT NULL DEFAULT '';

-- 4. Perbarui RPC create_pos_order (backward-compatible dengan p_discount & p_note)
CREATE OR REPLACE FUNCTION create_pos_order(
  p_outlet_id     INT,
  p_order_no      TEXT,
  p_business_date DATE,
  p_cashier_name  TEXT,
  p_method        TEXT,
  p_total         NUMERIC,
  p_cash_received NUMERIC,
  p_change_given  NUMERIC,
  p_items         JSONB,
  p_discount      NUMERIC DEFAULT 0,
  p_note          TEXT DEFAULT ''
) RETURNS BIGINT AS $$
DECLARE
  v_order_id BIGINT;
  v_item     JSONB;
  v_menu_id  INT;
BEGIN
  INSERT INTO orders (outlet_id, order_no, business_date, cashier_name, status, total, discount_amount, order_note)
  VALUES (
    p_outlet_id, p_order_no, p_business_date,
    COALESCE(p_cashier_name, ''), 'paid', p_total,
    COALESCE(p_discount, 0), COALESCE(p_note, '')
  )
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
