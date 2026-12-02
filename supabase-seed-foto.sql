-- =====================================================================
-- ISI OTOMATIS URL FOTO PRODUK AWAL UNTUK MENU SHI KEBAB
-- Jalankan di Supabase Dashboard -> SQL Editor -> New Query
-- (Bisa diubah kapan saja lewat Owner -> Menu & Promo -> Daftar Menu)
-- =====================================================================

UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1529006557810-274b9b2fc783?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Kebab Sapi Kentang', 'Kebab Ayam Sosis') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1778168199427-4e839943d20f?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Kebab Sapi Telur', 'Kebab Ayam Telur') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1676300187013-7540d4e9440d?auto=format&fit=crop&w=480&q=75' WHERE name = 'Kebab Sapi Sosis' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1561651823-34feb02250e4?auto=format&fit=crop&w=480&q=75' WHERE name = 'Kebab Sapi Ayam' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1633321702518-7feccafb94d5?auto=format&fit=crop&w=480&q=75' WHERE name = 'Kebab Ayam Kentang' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1515022376298-7333f33e704b?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Risol Mayo', 'Sosis Solo') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1786114576679-072a22e2384c?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Risol Matcha', 'Topping Green Tea') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1728034319857-759b36c35a8d?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Risol Choco Cruncy', 'Topping Nutella', 'Topping Choco Almond', 'Topping Tiramisu Oreo', 'Topping Choco Cheese') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1682117650826-881357860ec9?auto=format&fit=crop&w=480&q=75' WHERE name = 'French Fries Cheese' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1678465952838-c9d7f5daaa65?auto=format&fit=crop&w=480&q=75' WHERE name = 'Croffle Original' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1641924675534-bec33d867137?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Croffle Brown Sugar', 'Squad Box (Isi 6 Croffle)') AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1766238955595-a1aed45faf9a?auto=format&fit=crop&w=480&q=75' WHERE name = 'Mini Box (Isi 4 Croffle)' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1777627828619-01253d9ee6c2?auto=format&fit=crop&w=480&q=75' WHERE name = 'Jumbo Box (Isi 10 Croffle)' AND COALESCE(image_url, '') = '';
UPDATE menu_items SET image_url = 'https://images.unsplash.com/photo-1721324464134-9617d28687f9?auto=format&fit=crop&w=480&q=75' WHERE name IN ('Topping Strawberry', 'Topping Red Velvet') AND COALESCE(image_url, '') = '';
