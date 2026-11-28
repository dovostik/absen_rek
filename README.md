# Absen Reklamasi — PT Hamparan Mulya

Digitalisasi absen karyawan harian reklamasi: karyawan absen **masuk & pulang** dari HP
masing-masing, **GL menyetujui** tiap hari, lalu admin mencetak **rekap absen** dan
**slip gaji per orang** (PDF, siap dicetak di printer dot matrix / kertas karbon) —
format meniru Excel rekapan yang selama ini dipakai.

## Isi repo

| Folder | Isi |
|---|---|
| `supabase/migrations/` | Skema database, validasi anti-curang, RLS (jalankan berurutan) |
| `web/` | Web admin & GL (HTML + JS statis, tanpa build) |
| `mobile/` | Aplikasi Android (Flutter) untuk **HP kiosk nursery**: registrasi wajah, scan & kenali wajah otomatis, antrean offline — lihat `mobile/README.md` |

## Kategori harian

| Kategori | Dibayar oleh | Cetakan |
|---|---|---|
| Harian **Hajak** | Tim reklamasi | Rekap + slip per orang |
| Harian **Sabuh** | Tim reklamasi | Rekap + slip per orang + **bantuan transport** untuk Martoyo: rekap khusus A4 + slip (Rp10.000 × hari masuk warga) |
| Harian **Enviro** | HRD | Rekap saja (disetor ke HRD) |

Upah default Rp130.000/hari (bisa diubah per kategori atau per karyawan).

## Alur

0. **Karyawan** mendaftarkan HP-nya sekali (foto wajah) di aplikasi; **GL memverifikasi**
   di web (tab *Verifikasi HP*) sambil mencocokkan foto dengan orangnya.
1. **Karyawan** absen masuk & pulang di aplikasi Android: selfie + cek wajah asli (kedip/menoleh/senyum acak),
   GPS harus di dalam polygon area kerja, fake GPS ditolak, HP terkunci ke satu karyawan.
   Tanpa sinyal → disimpan di HP dengan waktu GPS, terkirim otomatis saat ada sinyal.
   HP rusak/mati → absen di **HP kiosk** di area kerja (tetap pakai wajah sendiri).
2. **Server** (`absen_kirim`) memeriksa ulang semuanya. Percobaan yang ditolak tetap dicatat
   (tab *Percobaan Ditolak*) supaya kelihatan siapa yang mencoba mengakali.
3. **GL** membuka tab *Persetujuan*: melihat jam, selfie (di samping foto wajah saat daftar), titik peta, lalu memutuskan
   Hadir / ½ Hari / Off / Izin / Sakit / Alpa / Tolak. **Hanya GL** yang bisa memutuskan.
4. **Admin** membuka *Rekap & Cetak* → pilih periode & kategori → *Cetak Rekap (A4)* /
   *Cetak Slip Gaji* → simpan PDF atau langsung cetak. Setelah gaji dibayar, periode
   **ditutup** sehingga data tidak bisa diubah lagi.

## Pemasangan

### Status pemasangan
- Database terpasang di project Supabase **webgis-reklamasi-hm** (berbagi akun login dengan web GIS).
- Absen dilakukan di **satu HP kiosk di nursery**; area absen = polygon `nursery_fitur` web GIS (toleransi 50 m,
  `absen_setting.area_nursery_webgis`). Opsi area blok reklamasi tersedia tapi dimatikan (`area_blok_webgis`).
- Karyawan **tidak perlu akun**: wajah diregistrasi sekali di kiosk, lalu cukup scan wajah.
- HP kiosk **tanpa login & tanpa PIN**: HP minta jadi kiosk saat pertama dibuka, disetujui GL/admin di website
  (tab *HP Kiosk*). Semua pengaturan, verifikasi wajah, dan persetujuan absen dilakukan di website.
- Crew terlambat tetap dihitung masuk, dengan catatan menit telat (jam masuk di *Pengaturan → Jam kerja*).
- `web/js/config.js` dan APK sudah berisi alamat server ini.

### 1. Database (Supabase)
1. Buat project Supabase (gratis) atau pakai project yang sudah ada — semua tabel memakai
   prefix `absen_`, jadi aman berdampingan dengan aplikasi lain.
2. Jalankan file di `supabase/migrations/` **berurutan** lewat SQL Editor.
3. Buat akun admin di *Authentication → Add user* (centang *Auto Confirm User*), lalu jalankan:
   ```sql
   insert into public.absen_pengguna (user_id, nama, peran)
   select id, 'Nama Admin', 'admin' from auth.users where email = 'email-admin@contoh.com';
   ```
4. Akun GL, karyawan, dan HP kiosk dibuat dengan cara yang sama di Supabase, lalu diberi
   peran dari web (tab *Pengguna*).

### 2. Web
1. Isi `web/js/config.js` dengan **Project URL** dan **publishable/anon key**
   (Supabase → Settings → API). Key ini memang untuk publik; data dijaga oleh RLS.
2. Hosting gratis di Cloudflare Pages: *Create project → Connect to Git →* pilih repo ini,
   **Build command** kosong, **Build output directory** `web`.
3. Coba tanpa database: buka `index.html?demo=1` (data contoh dari Excel Ags–Sep 2026).

### 3. Isi data awal (tab Admin)
- **Area Kerja**: unggah polygon blok kerja sebagai GeoJSON EPSG:4326 (ekspor dari QGIS / web GIS).
- **Karyawan**: nama, jabatan, kategori, GL penanggung jawab.
- **Periode**: default 26 s.d. 25; tanggal selesai bisa dimajukan (mis. tutup tgl 21, gaji tgl 30).
- **Pengaturan**: penandatangan rekap, ukuran kertas slip (default 241 × 140 mm — sesuaikan
  setelah kertas karbon diukur), ambang skor wajah & akurasi GPS.

## Mencetak di printer dot matrix
PDF slip dibuat dengan ukuran halaman = ukuran kertas di *Pengaturan*. Saat mencetak pilih
ukuran kertas yang sama di driver printer dan **skala 100% / Actual size**. Printer dot matrix
mengetuk kertas, jadi lapisan karbon ikut tercetak walaupun sumbernya PDF.

## Catatan keamanan
- Tabel `absen_log` hanya bisa diisi lewat fungsi `absen_kirim` (tidak ada insert langsung).
- `absen_harian` hanya bisa diubah peran **GL**, dan terkunci setelah periode ditutup.
- Deteksi fake GPS & cek wajah asli (liveness) dilakukan di aplikasi Android (web tidak bisa
  mendeteksi fake GPS); server menolak data yang tidak menyertakan hasil pemeriksaan tersebut.
- Identitas dijaga oleh HP terikat + verifikasi GL + GL membandingkan selfie dengan foto daftar.
  Pencocokan wajah otomatis (skor kemiripan) belum aktif; kolom & ambangnya sudah disiapkan
  (`ambang_wajah.min_skor`, 0 = nonaktif).
