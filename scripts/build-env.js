// Script build otomatis untuk Vercel & lokal
// Membaca Environment Variables (Vercel / .env) lalu menghasilkan dist/ siap publish.
const fs = require("fs");
const path = require("path");

const root = path.resolve(__dirname, "..");
const dist = path.join(root, "dist");

// Muat .env lokal jika ada (tanpa library tambahan)
const dotenvPath = path.join(root, ".env");
if (fs.existsSync(dotenvPath)) {
  const lines = fs.readFileSync(dotenvPath, "utf8").split(/\r?\n/);
  for (const line of lines) {
    const trimmed = line.trim();
    if (!trimmed || trimmed.startsWith("#")) continue;
    const eq = trimmed.indexOf("=");
    if (eq === -1) continue;
    const key = trimmed.slice(0, eq).trim();
    const val = trimmed.slice(eq + 1).trim().replace(/^["']|["']$/g, "");
    if (!(key in process.env)) process.env[key] = val;
  }
}

fs.mkdirSync(dist, { recursive: true });

// Salin aset statis ke dist/
const filesToCopy = ["index.html", "manifest.json", "sw.js", "icon.svg"];
for (const f of filesToCopy) {
  const src = path.join(root, f);
  if (fs.existsSync(src)) {
    fs.copyFileSync(src, path.join(dist, f));
  }
}

// Generate dist/env.js dari Environment Variables
const envObj = {
  SUPABASE_URL: process.env.SUPABASE_URL || "",
  SUPABASE_ANON_KEY: process.env.SUPABASE_ANON_KEY || "",
  OUTLET_ID: Number(process.env.OUTLET_ID || 1),
  OUTLET_NAME: process.env.OUTLET_NAME || "Shi Kebab & Shi Croffle",
  REQUIRE_AUTH: String(process.env.REQUIRE_AUTH || "false").toLowerCase() === "true"
};

const envContent =
  "// Generated automatically by scripts/build-env.js\n" +
  "window.__ENV__ = " + JSON.stringify(envObj, null, 2) + ";\n";

fs.writeFileSync(path.join(dist, "env.js"), envContent, "utf8");
console.log("Build selesai -> dist/ siap deploy ke Vercel.");
console.log("SUPABASE_URL terdeteksi:", envObj.SUPABASE_URL ? "YA" : "BELUM DIISI");
console.log("REQUIRE_AUTH:", envObj.REQUIRE_AUTH ? "AKTIF (Wajib Login)" : "NONAKTIF (Langsung Masuk)");
