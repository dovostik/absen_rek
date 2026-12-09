import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../layanan/antrean.dart';

String jamWib(DateTime utc) {
  final w = utc.toUtc().add(offsetWib);
  return '${w.hour.toString().padLeft(2, '0')}:${w.minute.toString().padLeft(2, '0')}';
}

class TombolBesar extends StatelessWidget {
  final String label;
  final IconData ikon;
  final Color warna;
  final VoidCallback? onTap;
  const TombolBesar({super.key, required this.label, required this.ikon, required this.warna, this.onTap});

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 64,
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: warna, textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          onPressed: onTap,
          icon: Icon(ikon, size: 28),
          label: Text(label),
        ),
      );
}

class KotakStatus extends StatelessWidget {
  final String judul;
  final ItemAbsen? item;
  const KotakStatus({super.key, required this.judul, this.item});

  @override
  Widget build(BuildContext context) {
    final it = item;
    final (warna, teks) = it == null
        ? (Colors.grey.shade200, 'Belum')
        : it.status == 'menunggu'
            ? (Colors.amber.shade100, '${jamWib(it.waktuGps)} · belum terkirim')
            : it.diterima == true
                ? (Colors.green.shade100, '${jamWib(it.waktuGps)} · diterima')
                : (Colors.red.shade100, '${jamWib(it.waktuGps)} · ditolak');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: warna, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(judul, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(teks),
      ]),
    );
  }
}

class StatusAntrean extends StatelessWidget {
  const StatusAntrean({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Antrean.i,
        builder: (context, _) {
          final n = Antrean.i.jumlahMenunggu;
          if (n == 0) return const SizedBox.shrink();
          return Card(
            color: Colors.amber.shade50,
            child: ListTile(
              leading: const Icon(Icons.cloud_off),
              title: Text('$n absen belum terkirim'),
              subtitle: const Text('Terkirim otomatis saat ada internet'),
              trailing: Antrean.i.sedangKirim
                  ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                  : TextButton(onPressed: () => Antrean.i.kirim(), child: const Text('Kirim')),
            ),
          );
        },
      );
}

class BarisRiwayat extends StatelessWidget {
  final ItemAbsen item;
  final bool tampilNama;
  const BarisRiwayat({super.key, required this.item, this.tampilNama = false});

  @override
  Widget build(BuildContext context) {
    final it = item;
    final (ikon, warna, ket) = switch (it.status) {
      'menunggu' => (Icons.schedule, Colors.amber.shade800,
          'Tersimpan di HP, belum terkirim${it.percobaan > 0 ? ' (dicoba ${it.percobaan}×)' : ''}'),
      'gagal' => (Icons.error_outline, Colors.red, it.pesan ?? 'Gagal'),
      _ => it.diterima == true
          ? (Icons.check_circle, Colors.green, 'Diterima')
          : (Icons.cancel, Colors.red, 'Ditolak: ${it.alasan.map(teksAlasan).join(', ')}'),
    };
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(ikon, color: warna),
      title: Text('${tampilNama ? '${it.karyawanNama} · ' : ''}${it.jenis == 'masuk' ? 'Masuk' : 'Pulang'} · ${it.tanggalWib} ${jamWib(it.waktuGps)}'),
      subtitle: Text(ket),
    );
  }
}
