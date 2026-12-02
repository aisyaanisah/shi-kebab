-- =====================================================================
-- PATCH SUPABASE: PEMOTONGAN OTOMATIS KANTONG PLASTIK KRESEK PER ORDER
-- Aturan per transaksi:
-- - Risol / Sosis Solo : >= 3 pcs -> FLOOR(qty / 3) lembar kresek
-- - Kebab              : CEIL(qty / 3) lembar kresek
-- - Box Croffle        : CEIL(qty / 2) lembar kresek
-- - Croffle / Fries    : CEIL(qty / 4) lembar kresek
-- - Topping            : 0 (ikut menu utama)
-- Jika satuan bahan 'Kantong Plastik Kresek' = 'Pak' (isi 50 lembar),
-- otomatis dikonversi menjadi lembar / 50.0.
-- =====================================================================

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
  v_order_id      BIGINT;
  v_item          JSONB;
  v_menu_id       INT;
  v_nm            TEXT;
  v_q             INT;
  v_risol         INT := 0;
  v_kebab         INT := 0;
  v_box           INT := 0;
  v_lain          INT := 0;
  v_lembar        INT := 0;
  v_kresek_id     INT;
  v_kresek_unit   TEXT;
  v_kresek_qty    NUMERIC(14,4);
BEGIN
  INSERT INTO orders (outlet_id, order_no, business_date, cashier_name, status, total)
  VALUES (p_outlet_id, p_order_no, p_business_date, COALESCE(p_cashier_name, ''), 'paid', p_total)
  RETURNING id INTO v_order_id;

  INSERT INTO payments (order_id, method, amount, cash_received, change_given)
  VALUES (v_order_id, p_method, p_total, p_cash_received, p_change_given);

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_nm := COALESCE(v_item->>'name', '');
    v_q  := COALESCE((v_item->>'qty')::INT, 0);

    SELECT id INTO v_menu_id FROM menu_items WHERE name = v_nm LIMIT 1;
    IF v_menu_id IS NOT NULL AND v_q > 0 THEN
      INSERT INTO order_items (order_id, menu_item_id, item_name, qty, unit_price)
      VALUES (v_order_id, v_menu_id, v_nm, v_q, (v_item->>'price')::NUMERIC);
    END IF;

    -- Hitung kebutuhan Kantong Plastik Kresek per transaksi
    IF v_q > 0 AND lower(v_nm) NOT LIKE 'topping%' THEN
      IF lower(v_nm) LIKE '%risol%' OR lower(v_nm) LIKE '%sosis solo%' THEN
        v_risol := v_risol + v_q;
      ELSIF lower(v_nm) LIKE 'kebab%' THEN
        v_kebab := v_kebab + v_q;
      ELSIF lower(v_nm) LIKE '%box%' THEN
        v_box := v_box + v_q;
      ELSE
        v_lain := v_lain + v_q;
      END IF;
    END IF;
  END LOOP;

  IF v_risol >= 3 THEN v_lembar := v_lembar + (v_risol / 3); END IF;
  IF v_kebab > 0  THEN v_lembar := v_lembar + CEIL(v_kebab::NUMERIC / 3)::INT; END IF;
  IF v_box > 0    THEN v_lembar := v_lembar + CEIL(v_box::NUMERIC / 2)::INT; END IF;
  IF v_lain > 0   THEN v_lembar := v_lembar + CEIL(v_lain::NUMERIC / 4)::INT; END IF;

  IF v_lembar > 0 THEN
    SELECT id, unit INTO v_kresek_id, v_kresek_unit
    FROM ingredients
    WHERE active AND lower(name) LIKE '%kresek%'
    LIMIT 1;

    IF v_kresek_id IS NOT NULL THEN
      v_kresek_qty := CASE WHEN lower(COALESCE(v_kresek_unit,'')) LIKE '%pak%'
                           THEN v_lembar::NUMERIC / 50.0
                           ELSE v_lembar::NUMERIC END;
      INSERT INTO stock_movements (outlet_id, ingredient_id, business_date, type, qty, note)
      VALUES (p_outlet_id, v_kresek_id, p_business_date, 'usage_auto', -v_kresek_qty, 'Kresek otomatis order ' || p_order_no);
    END IF;
  END IF;

  RETURN v_order_id;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER;
