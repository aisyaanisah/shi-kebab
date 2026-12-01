-- =====================================================================
-- KUNCI KEAMANAN PRODUKSI (RLS KHUSUS USER LOGIN SUPABASE AUTH)
-- Jalankan script ini di Supabase Dashboard -> SQL Editor SETELAH Anda:
-- 1) Menjalankan supabase-pos-shi.sql
-- 2) Membuat akun kasir/owner di Supabase -> Authentication -> Users
-- 3) Mengatur REQUIRE_AUTH=true di Environment Variables Vercel
-- =====================================================================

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
    EXECUTE format('DROP POLICY IF EXISTS "pos_auth_only" ON %I;', t);
    EXECUTE format('CREATE POLICY "pos_auth_only" ON %I FOR ALL TO authenticated USING (true) WITH CHECK (true);', t);
  END LOOP;
END $$;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE EXECUTE ON FUNCTION create_pos_order(INT,TEXT,DATE,TEXT,TEXT,NUMERIC,NUMERIC,NUMERIC,JSONB) FROM anon;

GRANT USAGE ON SCHEMA public TO authenticated;
GRANT ALL ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO authenticated;
GRANT EXECUTE ON FUNCTION create_pos_order(INT,TEXT,DATE,TEXT,TEXT,NUMERIC,NUMERIC,NUMERIC,JSONB) TO authenticated;
