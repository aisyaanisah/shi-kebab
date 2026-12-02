-- =====================================================================
-- TAMBAH MASTER BAHAN KRESEK KECIL & KRESEK BESAR DI SUPABASE
-- + PASTIKAN create_pos_order TIDAK POTONG KRESEK OTOMATIS LAGI
--   (KARENA KINI KASIR YANG MEMILIH KRESEK KECIL / BESAR / TANPA KRESEK)
-- Jalankan di Supabase Dashboard -> SQL Editor -> New Query
-- =====================================================================

-- 1. Tambah 2 bahan kemasan baru (aman dijalankan berkali-kali)
INSERT INTO ingredients (code, name, unit, group_name, initial_stock, default_in, min_stock, warehouse_initial, warehouse_min)
VALUES
  (NULL, 'Kantong Plastik Kresek Kecil', 'Pak', 'Kemasan', 10, 5, 3, 20, 6),
  (NULL, 'Kantong Plastik Kresek Besar', 'Pak', 'Kemasan', 10, 5, 3, 20, 6)
ON CONFLICT (name) DO NOTHING;

-- 2. Bersihkan logika kresek otomatis lama di create_pos_order agar tidak double-potong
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
