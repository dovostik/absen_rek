import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../layanan/antrean.dart';
import '../layanan/sesi.dart';
import 'alur_absen.dart';
import 'widget.dart';

/// Layar utama karyawan: absen masuk / pulang dari HP sendiri.
class Beranda extends StatefulWidget {
  final Profil profil;
  final VoidCallback onKeluar;
  const Beranda({super.key, required this.profil, required this.onKeluar});

  @override
  State<Beranda> createState() => _BerandaState();
}

class _BerandaState extends State<Beranda> {
  late Profil _p = widget.profil;
  String? _deviceId;

  @override
  void initState() {
    super.initState();
    Sesi.deviceId().then((d) => setState(() => _deviceId = d));
  }

  Future<void> _segarkan() async {
    final p = await Sesi.muatProfil();
    if (p != null && mounted) setState(() => _p = p);
    await Antrean.i.kirim();
  }

  String get _hariIni => DateTime.now().toUtc().add(offsetWib).toIso8601String().substring(0, 10);

  @override
  Widget build(BuildContext context) {
    final hpSaya = _deviceId != null && _p.deviceTerikat == _deviceId;
    final bolehAbsen = hpSaya && _p.deviceTerverifikasi;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Absen Reklamasi'),
        actions: [IconButton(onPressed: widget.onKeluar, icon: const Icon(Icons.logout), tooltip: 'Keluar')],
      ),
      body: RefreshIndicator(
        onRefresh: _segarkan,
        child: ListenableBuilder(
          listenable: Antrean.i,
          builder: (context, _) {
            final milik = Antrean.i.semua.where((e) => e.karyawanId == _p.karyawanId).toList();
            final hariIni = milik.where((e) => e.tanggalWib == _hariIni).toList();
            ItemAbsen? cari(String j) => hariIni.where((e) => e.jenis == j).firstOrNull;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(_p.karyawanNama ?? _p.nama, style: Theme.of(context).textTheme.headlineSmall),
                Text(DateFormat('EEEE, d MMMM y', 'id').format(DateTime.now()),
                    style: Theme.of(context).textTheme.bodyMedium),
                const SizedBox(height: 12),
                if (!hpSaya || !_p.deviceTerverifikasi) _kartuStatusHp(hpSaya),
                Row(children: [
                  Expanded(child: KotakStatus(judul: 'Masuk', item: cari('masuk'))),
                  const SizedBox(width: 10),
                  Expanded(child: KotakStatus(judul: 'Pulang', item: cari('pulang'))),
                ]),
                const SizedBox(height: 16),
                TombolBesar(
                  label: 'ABSEN MASUK',
                  ikon: Icons.login,
                  warna: Colors.green.shade700,
                  onTap: bolehAbsen ? () => _absen('masuk') : null,
                ),
                const SizedBox(height: 10),
                TombolBesar(
                  label: 'ABSEN PULANG',
                  ikon: Icons.logout,
                  warna: Colors.orange.shade800,
                  onTap: bolehAbsen ? () => _absen('pulang') : null,
                ),
                const SizedBox(height: 16),
                StatusAntrean(),
                const SizedBox(height: 8),
                const Text('Riwayat di HP ini', style: TextStyle(fontWeight: FontWeight.w600)),
                ...milik.take(30).map((e) => BarisRiwayat(item: e)),
                const SizedBox(height: 24),
                Text('ID HP: ${_deviceId ?? '-'}', style: const TextStyle(color: Colors.grey, fontSize: 12)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _kartuStatusHp(bool hpSaya) {
    String teks;
    Widget? aksi;
    if (_p.deviceTerikat == null) {
      teks = 'HP ini belum didaftarkan. Daftarkan sekali (foto wajah), lalu minta GL memverifikasi.';
      aksi = FilledButton.icon(
        onPressed: () async {
          if (await daftarkanHp(context, _p)) await _segarkan();
        },
        icon: const Icon(Icons.phone_android),
        label: const Text('Daftarkan HP ini'),
      );
    } else if (!hpSaya) {
      teks = 'Akun ini terikat ke HP lain. Absen hanya bisa dari HP tersebut. Kalau ganti HP, minta admin "Lepas HP".';
    } else {
      teks = 'HP sudah didaftarkan, menunggu verifikasi GL. Tarik layar ke bawah untuk memperbarui.';
    }
    return Card(
      color: Colors.amber.shade50,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(teks),
          if (aksi != null) ...[const SizedBox(height: 10), aksi],
        ]),
      ),
    );
  }

  Future<void> _absen(String jenis) async {
    await jalankanAbsen(context, karyawanId: _p.karyawanId!, karyawanNama: _p.karyawanNama ?? _p.nama, jenis: jenis);
    if (mounted) setState(() {});
  }
}
