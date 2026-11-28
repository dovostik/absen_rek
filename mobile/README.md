# Aplikasi Android — Absen Reklamasi (Kiosk Nursery)

Flutter. Dipasang di **satu HP kiosk** (aset nursery). Login sekali dengan akun **GL/admin web GIS**.

## Alur
1. **Daftarkan HP kiosk**: Menu → *Daftarkan HP ini sebagai kiosk* (sekali).
2. **Registrasi wajah** (GL/admin): Menu → *Registrasi wajah* → pilih nama → 3 foto otomatis
   (lurus + kedip, toleh ke satu sisi, toleh ke sisi lain). Butuh internet.
3. **Absen**: karyawan berdiri di depan HP → kedip → foto otomatis → wajah dikenali tanpa memilih nama →
   layar menampilkan **foto, nama, tanggal & jam** + MASUK / PULANG.
   - Belum absen hari ini → MASUK; sudah masuk ≥ 60 menit → PULANG; scan ulang < 60 menit diabaikan.
   - Tidak dikenali → bisa *Pilih nama* (tetap dikirim dengan data wajah; server menilai & GL memeriksa).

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
