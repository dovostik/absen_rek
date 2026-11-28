// Service worker sederhana: supaya website bisa dipasang sebagai ikon di HP.
// Selalu ambil versi terbaru dari internet; cadangan dari cache hanya saat tanpa sinyal.
const CACHE = 'absen-rek-v2';
const INTI = ['./', './index.html', './cetak.html', './css/app.css', './css/cetak.css',
  './js/app.js', './js/data.js', './js/rekap.js', './js/cetak.js', './js/demo.js', './js/config.js',
  './ikon/ikon-192.png', './js/pdf.js', './lib/jspdf.umd.min.js', './lib/html2canvas.min.js'];

self.addEventListener('install', (e) => {
  e.waitUntil(caches.open(CACHE).then((c) => c.addAll(INTI)).catch(() => {}));
  self.skipWaiting();
});
self.addEventListener('activate', (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE).map((k) => caches.delete(k)))));
  self.clients.claim();
});
self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== location.origin) return; // data Supabase tidak disentuh
  e.respondWith(fetch(req).then((res) => {
    if (res.ok) { const salin = res.clone(); caches.open(CACHE).then((c) => c.put(req, salin)); }
    return res;
  }).catch(() => caches.match(req, { ignoreSearch: true })));
});
