# Aplikasi Android — Kiosk Absen Nursery (tanpa login)

Flutter. Dipasang di **satu HP kiosk** (aset nursery). **Tidak ada login dan tidak ada PIN** —
semua pengaturan & persetujuan dilakukan GL/admin di website `absen-rek.pages.dev`.

## Alur
1. **Pasang APK & buka** → HP otomatis meminta jadi kiosk; layar menampilkan **ID HP**.
2. **Website → tab HP Kiosk → Setujui** (cocokkan ID HP). Aplikasi otomatis terbuka ke layar absen.
3. **Daftar wajah** (sekali per crew): Menu → *Daftar wajah (crew baru)* → pilih nama (hanya nama yang
   belum punya wajah) → 3 foto otomatis. Langsung bisa absen; GL memverifikasi di website → *Verifikasi Wajah*.
   Wajah salah? GL **Hapus wajah** di website → crew daftar ulang di kiosk.
4. **Absen**: berdiri di depan HP → cek wajah asli → foto otomatis → dikenali tanpa memilih nama →
   tampil **foto, nama, tanggal & jam** + MASUK / PULANG (+ **TERLAMBAT x MENIT** bila telat).
   - Belum absen hari ini → MASUK; sudah masuk ≥ 60 menit → PULANG; scan ulang < 60 menit diabaikan.

## Identitas HP (pengganti login)
- Saat pertama dibuka, HP membuat **kunci rahasia acak** (disimpan terenkripsi Android Keystore).
  Server hanya menyimpan hash-nya. Semua akses kiosk lewat fungsi `absen_kiosk_*` yang memeriksa
  ID HP + kunci + status disetujui.
- Aplikasi dipasang ulang → kunci baru → HP harus **Hapus** di website lalu disetujui lagi.

## Keamanan absen
- Cek wajah asli (kedip, atau toleh-lalu-lurus di mode foto) sebelum foto diambil.
- Pengenalan wajah di HP dengan **FaceNet** (TFLite, vektor 128); server **menghitung ulang** kemiripan.
- GPS menyala terus; posisi harus di polygon **nursery** (`nursery_fitur` web GIS); fake GPS ditolak.
- Waktu absen = jam HP dikoreksi jam satelit GPS.
- Offline: absen + selfie disimpan, terkirim otomatis saat ada sinyal (tanpa dobel).

## Build
```bash
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64 \
  --dart-define=SUPABASE_URL=https://suunhepmabglxfckkydr.supabase.co \
  --dart-define=SUPABASE_KEY=sb_publishable_...
```
Kunci tanda tangan rilis di `android/key.properties` (tidak masuk git). **Selalu pakai kunci yang sama.**
R8/minify dimatikan karena merusak ML Kit di APK rilis.

## Lisensi model
`assets/model/facenet.tflite` dari [FaceRecognition_With_FaceNet_Android](https://github.com/shubham0204/FaceRecognition_With_FaceNet_Android)
(Apache-2.0, lihat `assets/model/LICENSE-facenet-android.txt`), dikonversi dari keras-facenet (nyoki-mtl).
