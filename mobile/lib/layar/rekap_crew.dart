import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../layanan/data_kiosk.dart';
import '../layanan/sesi.dart';

/// Rekap kehadiran periode berjalan milik crew (dibuka setelah scan wajah).
/// Hajak & Sabuh: 26 s.d. 25 — Enviro: 21 s.d. 20.
class LayarRekapCrew extends StatefulWidget {
  final KaryawanKiosk karyawan;
  const LayarRekapCrew({super.key, required this.karyawan});

  @override
  State<LayarRekapCrew> createState() => _LayarRekapCrewState();
}

class _LayarRekapCrewState extends State<LayarRekapCrew> {
  Map<String, dynamic>? _data;
  String? _galat;
  Timer? _tutup;
  int _sisa = 60;

  static const _bulan = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
  static const _hari = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
  static const _kuning = Color(0xFFFFF176);

  @override
  void initState() {
    super.initState();
    _muat();
    // HP kiosk dipakai bersama: rekap tertutup sendiri setelah 60 detik
    _tutup = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _sisa--);
      if (_sisa <= 0) Navigator.of(context).maybePop();
    });
  }

  @override
  void dispose() {
    _tutup?.cancel();
    super.dispose();
  }

  Future<void> _muat() async {
    try {
      final r = await sb.rpc('absen_kiosk_rekap',
          params: {...await Sesi.identitas(), 'p_karyawan': widget.karyawan.id}).timeout(const Duration(seconds: 20));
      if (mounted) setState(() => _data = Map<String, dynamic>.from(r as Map));
    } catch (e) {
      if (mounted) {
        setState(() => _galat = e.toString().contains('KIOSK_BELUM')
            ? 'HP kiosk belum disetujui admin.'
            : 'Rekap butuh internet. Coba lagi saat ada sinyal.');
      }
    }
  }

  String _tgl(String iso, {bool hari = true}) {
    final d = DateTime.parse(iso);
    final t = '${d.day} ${_bulan[d.month - 1]}';
    return hari ? '${_hari[d.weekday - 1]}, $t' : '$t ${d.year}';
  }

  /// Teks & warna kolom keterangan
  (String, Color?, Color) _ket(Map b) {
    switch (b['status']) {
      case 'hadir':
        return (b['otomatis'] == true ? 'Masuk' : 'Masuk ✓GL', null, Colors.black87);
      case 'izin':
        return ('Izin', const Color(0xFFFFB74D), Colors.black87);
      case 'sakit':
        return ('Sakit', const Color(0xFFF8BBD0), Colors.black87);
      case 'alpa':
        return ('Alpa', const Color(0xFFE53935), Colors.white);
      case 'off':
        return ('Off', Colors.grey.shade300, Colors.black87);
      case 'tolak':
        return ('Ditolak GL', const Color(0xFFE53935), Colors.white);
      case 'menunggu':
        return ('Menunggu GL', Colors.blue.shade50, Colors.blue.shade900);
      default:
        return ('-', null, Colors.black45);
    }
  }

  Widget _sel(String teks, {int flex = 2, Color? latar, Color warna = Colors.black87, bool tebal = false}) => Expanded(
        flex: flex,
        child: Container(
          margin: const EdgeInsets.all(1.5),
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
          decoration: BoxDecoration(color: latar, borderRadius: BorderRadius.circular(6)),
          child: Text(teks,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: warna, fontWeight: tebal ? FontWeight.bold : FontWeight.normal)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: const Color(0xFF1F3B2D),
        foregroundColor: Colors.white,
        title: Text('Rekapan ${widget.karyawan.nama}'),
        actions: [
          Center(child: Padding(padding: const EdgeInsets.only(right: 12), child: Text('tutup ${_sisa}s'))),
        ],
      ),
      body: _galat != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_galat!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 20))))
          : d == null
              ? const Center(child: CircularProgressIndicator())
              : Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                    child: Column(children: [
                      Text('Periode ${_tgl(d['mulai'], hari: false)} s.d. ${_tgl(d['selesai'], hari: false)}',
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      if (d['sampai'] != null)
                        Text('Jumlah dihitung s.d. hari ini, ${_tgl(d['sampai'], hari: false)}',
                            style: const TextStyle(fontSize: 13, color: Colors.black54)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 6, alignment: WrapAlignment.center, children: [
                        _ringkas('Masuk', d['hadir'], Colors.green.shade100),
                        _ringkas('Izin', d['izin'], const Color(0xFFFFB74D)),
                        _ringkas('Sakit', d['sakit'], const Color(0xFFF8BBD0)),
                        _ringkas('Alpa', d['alpa'], const Color(0xFFE53935), putih: true),
                      ]),
                    ]),
                  ),
                  Container(
                    color: const Color(0xFF1F3B2D),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(children: [
                      _sel('Tanggal', flex: 3, warna: Colors.white, tebal: true),
                      _sel('IN', warna: Colors.white, tebal: true),
                      _sel('OUT', warna: Colors.white, tebal: true),
                      _sel('Telat', warna: Colors.white, tebal: true),
                      _sel('Cepat', warna: Colors.white, tebal: true),
                      _sel('Ket.', flex: 3, warna: Colors.white, tebal: true),
                    ]),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      children: [
                        for (final b in (d['baris'] as List).reversed.cast<Map>())
                          Builder(builder: (_) {
                            final telat = (b['telat'] as num? ?? 0).toInt();
                            final cepat = (b['cepat'] as num? ?? 0).toInt();
                            final (ket, latar, warna) = _ket(b);
                            return Container(
                              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Colors.grey.shade200))),
                              child: Row(children: [
                                _sel(_tgl(b['tanggal']), flex: 3),
                                _sel(b['jam_in'] ?? '-'),
                                _sel(b['jam_out'] ?? '-'),
                                _sel(telat > 0 ? '$telat' : '0', latar: telat > 0 ? _kuning : null, tebal: telat > 0),
                                _sel(cepat > 0 ? '-$cepat' : '0', latar: cepat > 0 ? _kuning : null, tebal: cepat > 0),
                                _sel(ket, flex: 3, latar: latar, warna: warna, tebal: latar != null),
                              ]),
                            );
                          }),
                      ],
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 4, 12, 4),
                    child: Text('Telat & Cepat dalam menit. "Menunggu GL" = absen telat/pulang cepat yang belum disetujui GL.',
                        textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: Colors.black54)),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      child: SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1F3B2D)),
                          onPressed: () => Navigator.of(context).pop(),
                          icon: const Icon(Icons.close),
                          label: const Text('Tutup', style: TextStyle(fontSize: 18)),
                        ),
                      ),
                    ),
                  ),
                ]),
    );
  }

  Widget _ringkas(String label, dynamic n, Color warna, {bool putih = false}) => Chip(
        backgroundColor: warna,
        label: Text('$label: ${n ?? 0} hari',
            style: TextStyle(fontWeight: FontWeight.bold, color: putih ? Colors.white : Colors.black87)),
      );
}
