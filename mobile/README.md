# Aplikasi Android — Absen Reklamasi (Kiosk Nursery)

Flutter. Dipasang di **satu HP kiosk** (aset nursery). Login sekali dengan akun **GL/admin web GIS**.

## Alur
0. **Setel sekali**: login dengan akun GL/admin/kiosk. Akun disimpan terenkripsi di HP; sejak itu aplikasi
   **selalu langsung membuka layar absen** dan login ulang sendiri kalau sesi habis — tanpa pengawas.
1. **Daftarkan HP kiosk**: Menu → *Daftarkan HP ini sebagai kiosk* (PIN pengawas).
2. **Daftar wajah**:
   - *Mandiri* (tanpa PIN): Menu → *Daftar wajah (karyawan baru)* → hanya nama yang belum punya wajah.
     Absen langsung tercatat, ditandai **menunggu verifikasi GL** (web → Verifikasi Wajah).
   - *Pengawas* (PIN): registrasi / ulang wajah siapa saja, langsung terverifikasi.
   3 foto otomatis (lurus + cek asli, toleh ke satu sisi, toleh ke sisi lain). Butuh internet.
3. **Absen**: karyawan berdiri di depan HP → kedip → foto otomatis → wajah dikenali tanpa memilih nama →
   layar menampilkan **foto, nama, tanggal & jam** + MASUK / PULANG.
   - Belum absen hari ini → MASUK; sudah masuk ≥ 60 menit → PULANG; scan ulang < 60 menit diabaikan.
   - Tidak dikenali → bisa *Pilih nama* (tetap dikirim dengan data wajah; server menilai & GL memeriksa).

## PIN pengawas
Menu pengawas (registrasi ulang, daftarkan kiosk, ganti akun) butuh PIN. PIN awal **2580** — ganti di
web → Pengaturan → PIN pengawas kiosk. PIN dicek di HP (hash), jadi tetap jalan offline.

## Keamanan
- Kedip wajib sebelum foto (foto cetak tidak bisa berkedip).
- Pengenalan wajah di HP dengan **FaceNet** (TFLite, vektor 128) — cocok kalau kemiripan ≥ `min_skor`
  dan selisih dengan orang kedua ≥ `selisih_min` (setting `ambang_wajah`, dikalibrasi saat uji coba).
- Server **menghitung ulang** kemiripan dari vektor yang dikirim terhadap template wajah di database.
- GPS menyala terus; posisi harus di polygon **nursery** (`nursery_fitur` web GIS); fake GPS ditolak.
- Waktu absen = jam HP dikoreksi selisih dengan jam satelit GPS (mengubah jam HP tidak berpengaruh).
- Offline: absen + selfie disimpan, terkirim otomatis saat ada sinyal (tanpa dobel).

## Build
```bash
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64 \
  --dart-define=SUPABASE_URL=https://suunhepmabglxfckkydr.supabase.co \
  --dart-define=SUPABASE_KEY=sb_publishable_...
```
Kunci rilis di `android/key.properties` (tidak masuk git). **Selalu pakai kunci yang sama** untuk update.

## Lisensi model
`assets/model/facenet.tflite` dari [FaceRecognition_With_FaceNet_Android](https://github.com/shubham0204/FaceRecognition_With_FaceNet_Android)
(Apache-2.0, lihat `assets/model/LICENSE-facenet-android.txt`), dikonversi dari keras-facenet (nyoki-mtl).
