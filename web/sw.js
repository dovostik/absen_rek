// Service worker sederhana: supaya website bisa dipasang sebagai ikon di HP.
// Selalu ambil versi terbaru dari internet; cadangan dari cache hanya saat tanpa sinyal.
const CACHE = 'absen-rek-v3';
const INTI = ['./', './index.html', './cetak.html', './css/app.css', './css/cetak.css',
  './js/app.js', './js/data.js', './js/rekap.js', './js/cetak.js', './js/demo.js', './js/config.js',
  './ikon/ikon-192.png', './js/pdf.js', './js/notif.js', './lib/jspdf.umd.min.js', './lib/html2canvas.min.js'];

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

// ---------------- Notifikasi persetujuan (Web Push) ----------------
self.addEventListener('push', (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { judul: 'Absen Reklamasi', isi: e.data?.text() }; }
  e.waitUntil(self.registration.showNotification(d.judul || 'Absen Reklamasi', {
    body: d.isi || 'Ada yang perlu disetujui.',
    icon: 'ikon/ikon-192.png',
    badge: 'ikon/ikon-192.png',
    tag: d.tag || 'absen',
    renotify: true,
    data: { tab: d.tab || '' },
  }));
});

self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const tab = e.notification.data?.tab || '';
  const tujuan = new URL('index.html' + (tab ? `?tab=${tab}` : ''), self.registration.scope).href;
  e.waitUntil((async () => {
    const semua = await clients.matchAll({ type: 'window', includeUncontrolled: true });
    const ada = semua.find((c) => c.url.startsWith(self.registration.scope));
    if (ada) { ada.postMessage({ jenis: 'buka-tab', tab }); return ada.focus(); }
    return clients.openWindow(tujuan);
  })());
});
