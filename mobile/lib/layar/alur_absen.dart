import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../layanan/antrean.dart';
import '../layanan/lokasi.dart';
import '../layanan/sesi.dart';
import 'liveness.dart';

/// Salin foto dari cache kamera ke folder aplikasi supaya tidak terhapus
/// sebelum sempat terkirim (absen offline).
Future<String> _simpanFoto(String sumber, String nama) async {
  final dir = await getApplicationDocumentsDirectory();
  final folder = Directory('${dir.path}/foto_absen');
  await folder.create(recursive: true);
  final tujuan = '${folder.path}/$nama.jpg';
  await File(sumber).copy(tujuan);
  return tujuan;
}

Future<void> _info(BuildContext context, String judul, String isi, {bool baik = true}) {
  return showDialog(
    context: context,
    builder: (c) => AlertDialog(
      icon: Icon(baik ? Icons.check_circle : Icons.error, color: baik ? Colors.green : Colors.red, size: 48),
      title: Text(judul),
      content: Text(isi),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
    ),
  );
}

/// Alur absen lengkap: GPS → cek wajah asli → selfie → antrean → kirim.
Future<void> jalankanAbsen(
  BuildContext context, {
  required String karyawanId,
  required String karyawanNama,
  required String jenis,
}) async {
  final nav = Navigator.of(context);
  // GPS dicari bersamaan dengan cek wajah supaya tidak menunggu lama
  final posisiF = Lokasi.ambil();
  posisiF.ignore();

  final foto = await nav.push<String?>(MaterialPageRoute(
    builder: (_) => LayarLiveness(judul: 'Absen ${jenis == 'masuk' ? 'Masuk' : 'Pulang'} — $karyawanNama'),
  ));
  if (!context.mounted) return;
  if (foto == null) {
    await _info(context, 'Cek wajah gagal', 'Waktu habis atau wajah tidak terdeteksi. Coba lagi di tempat yang cukup terang.', baik: false);
    return;
  }

  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(children: [CircularProgressIndicator(), SizedBox(width: 16), Expanded(child: Text('Mengunci posisi GPS…'))]),
    ),
  );
  Posisi pos;
  try {
    pos = await posisiF;
  } catch (e) {
    nav.pop();
    if (context.mounted) await _info(context, 'GPS gagal', '$e', baik: false);
    return;
  }
  nav.pop();

  final clientId = const Uuid().v4();
  final fotoLokal = await _simpanFoto(foto, clientId);
  final item = ItemAbsen(
    clientId: clientId,
    karyawanId: karyawanId,
    karyawanNama: karyawanNama,
    jenis: jenis,
    fotoLokal: fotoLokal,
    payload: {
      'client_id': clientId,
      'karyawan_id': karyawanId,
      'jenis': jenis,
      'lat': pos.lat,
      'lon': pos.lon,
      'akurasi_m': double.parse(pos.akurasi.toStringAsFixed(1)),
      'waktu_gps': pos.waktuGps.toIso8601String(),
      'waktu_hp': DateTime.now().toUtc().toIso8601String(),
      'mock': pos.mock,
      'liveness_ok': true,
      'device_id': await Sesi.deviceId(),
    },
  );
  await Antrean.i.tambah(item);
  await Antrean.i.kirim();
  if (!context.mounted) return;

  final jamWib = pos.waktuGps.add(offsetWib);
  final jam = '${jamWib.hour.toString().padLeft(2, '0')}:${jamWib.minute.toString().padLeft(2, '0')}';
  if (item.status == 'menunggu') {
    await _info(context, 'Tersimpan di HP ($jam)',
        'Belum ada sinyal. Absen akan terkirim otomatis begitu ada internet — jangan hapus aplikasi.');
  } else if (item.status == 'gagal') {
    await _info(context, 'Gagal dikirim', item.pesan ?? '-', baik: false);
  } else if (item.diterima == true) {
    await _info(context, 'Absen ${jenis == 'masuk' ? 'masuk' : 'pulang'} diterima', '$karyawanNama · $jam WIB\nMenunggu persetujuan GL.');
  } else {
    await _info(context, 'Absen DITOLAK', item.alasan.map(teksAlasan).join('\n'), baik: false);
  }
}

/// Pendaftaran HP + foto wajah karyawan (butuh internet). Setelah itu GL
/// memverifikasi di web sebelum absen dari HP ini diterima.
Future<bool> daftarkanHp(BuildContext context, Profil p) async {
  final foto = await Navigator.of(context).push<String?>(MaterialPageRoute(
    builder: (_) => const LayarLiveness(judul: 'Daftar HP — foto wajah'),
  ));
  if (foto == null || !context.mounted) return false;
  try {
    final path = '${p.karyawanId}/daftar/${const Uuid().v4()}.jpg';
    await sb.storage.from(bucketFoto).upload(path, File(foto));
    await sb.rpc('absen_daftar_perangkat', params: {'p_device': await Sesi.deviceId(), 'p_foto': path});
    if (context.mounted) {
      await _info(context, 'HP terdaftar', 'Minta GL memverifikasi pendaftaran ini. Setelah diverifikasi, absen bisa dipakai.');
    }
    return true;
  } catch (e) {
    if (context.mounted) await _info(context, 'Gagal mendaftar', '$e\n\nPastikan ada internet.', baik: false);
    return false;
  }
}
