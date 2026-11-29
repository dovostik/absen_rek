// Diisi saat build:
//   flutter build apk --dart-define=SUPABASE_URL=https://xxx.supabase.co \
//                     --dart-define=SUPABASE_KEY=sb_publishable_xxx
// Bawaan = server webgis-reklamasi-hm, supaya APK tidak pernah meminta pengaturan awal.
// (Publishable key memang boleh ada di aplikasi; keamanan dijaga aturan RLS di server.)
const supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: 'https://suunhepmabglxfckkydr.supabase.co');
const supabaseKey = String.fromEnvironment('SUPABASE_KEY', defaultValue: 'sb_publishable_HWLLKhPSFsdyTHREzME9IA_fYvf8-Oo');

/// Zona waktu kerja (WIB). Dipakai untuk menentukan tanggal absen.
const offsetWib = Duration(hours: 7);

const bucketFoto = 'absen-foto';
