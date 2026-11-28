# Aplikasi Android — Absen Reklamasi

Flutter. Dipakai oleh **karyawan** (HP sendiri) dan **HP kiosk** di area kerja.

## Fitur
- Login akun Supabase; profil & antrean tersimpan di HP (tetap bisa absen tanpa sinyal).
- **Daftar HP sekali**: foto wajah + ID HP → GL memverifikasi di web.
- **Absen masuk / pulang**:
  1. GPS diambil langsung dari chip GPS (waktu satelit, bukan jam HP) + deteksi **fake GPS**.
  2. **Cek wajah asli** (ML Kit, offline): 2 tantangan acak — kedip / menoleh / senyum — lalu
     hadap lurus dan selfie otomatis. Foto cetak tidak bisa lolos.
  3. Masuk antrean → dikirim ke server (`absen_kirim`) yang memeriksa ulang HP terikat,
     fake GPS, akurasi, polygon area kerja.
- **Offline**: absen + selfie disimpan di HP, terkirim otomatis saat ada internet
  (saat koneksi kembali, aplikasi dibuka, atau tiap 3 menit). Kirim ulang aman (tidak dobel).
- **Mode kiosk** (akun berperan `kiosk`): pilih nama → masuk/pulang → cek wajah → selfie.

## Build
```bash
flutter pub get
flutter build apk --release --split-per-abi
# hasil: build/app/outputs/flutter-apk/app-arm64-v8a-release.apk  (HP Android umum)
#        build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk (HP lama 32-bit)
```
URL & key Supabase diisi di layar **Pengaturan awal** saat aplikasi pertama dibuka, atau
ditanam saat build: `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_KEY=...`.

### Kunci tanda tangan rilis
Buat `android/key.properties` (tidak masuk git):
```
storePassword=...
keyPassword=...
keyAlias=absenrek
storeFile=/path/ke/absen-rek-release.jks
```
**Selalu pakai kunci yang sama** untuk setiap update — kalau kuncinya beda, APK tidak bisa
menimpa versi lama dan ID HP karyawan berubah (harus daftar & verifikasi ulang).
