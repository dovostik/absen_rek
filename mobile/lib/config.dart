// Diisi saat build:
//   flutter build apk --dart-define=SUPABASE_URL=https://xxx.supabase.co \
//                     --dart-define=SUPABASE_KEY=sb_publishable_xxx
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseKey = String.fromEnvironment('SUPABASE_KEY');

/// Zona waktu kerja (WIB). Dipakai untuk menentukan tanggal absen.
const offsetWib = Duration(hours: 7);

const bucketFoto = 'absen-foto';
