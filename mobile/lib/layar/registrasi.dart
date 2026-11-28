import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../layanan/data_kiosk.dart';
import '../layanan/sesi.dart';
import '../layanan/wajah.dart';
import 'pemindai.dart';

/// Daftar karyawan + status registrasi wajah.
class LayarDaftarRegistrasi extends StatefulWidget {
  /// true = daftar mandiri oleh karyawan: hanya nama yang belum punya wajah,
  /// hasilnya menunggu verifikasi GL. false = pengawas (PIN): siapa saja.
  final bool mandiri;
  const LayarDaftarRegistrasi({super.key, this.mandiri = false});
  @override
  State<LayarDaftarRegistrasi> createState() => _LayarDaftarRegistrasiState();
}

class _LayarDaftarRegistrasiState extends State<LayarDaftarRegistrasi> {
  @override
  Widget build(BuildContext context) {
    final semua = DataKiosk.i.karyawan;
    final daftar = widget.mandiri ? semua.where((k) => !k.terdaftar).toList() : semua;
    final sudah = semua.where((k) => k.terdaftar).length;
    return Scaffold(
      appBar: AppBar(title: Text(widget.mandiri ? 'Daftar wajah — pilih namamu' : 'Registrasi wajah ($sudah/${semua.length})')),
      body: daftar.isEmpty
          ? Center(child: Text(widget.mandiri
              ? 'Semua karyawan sudah terdaftar. Kalau namamu tidak ada, hubungi admin.'
              : 'Belum ada data karyawan. Tambahkan di web admin lalu muat ulang data.'))
          : ListView.separated(
              itemCount: daftar.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final k = daftar[i];
                return ListTile(
                  leading: CircleAvatar(
                    radius: 26,
                    backgroundImage: k.fotoLokal != null && File(k.fotoLokal!).existsSync() ? FileImage(File(k.fotoLokal!)) : null,
                    child: k.fotoLokal == null ? Text(k.nama.substring(0, 1)) : null,
                  ),
                  title: Text(k.nama),
                  subtitle: Text('${k.kategori} · ${k.jabatan}'),
                  trailing: !k.terdaftar
                      ? const Chip(label: Text('Belum'))
                      : k.terverifikasi
                          ? const Chip(label: Text('Terdaftar'), avatar: Icon(Icons.check, color: Colors.green))
                          : const Chip(label: Text('Menunggu GL')),
                  onTap: () async {
                    final ok = await Navigator.push<bool>(context,
                        MaterialPageRoute(builder: (_) => LayarRegistrasiWajah(karyawan: k, mandiri: widget.mandiri)));
                    if (ok == true && context.mounted) {
                      if (widget.mandiri) {
                        Navigator.pop(context);
                      } else {
                        setState(() {});
                      }
                    }
                  },
                );
              },
            ),
    );
  }
}

/// Ambil 3 foto (lurus, toleh kiri, toleh kanan) → 3 vektor wajah.
class LayarRegistrasiWajah extends StatefulWidget {
  final KaryawanKiosk karyawan;
  final bool mandiri;
  const LayarRegistrasiWajah({super.key, required this.karyawan, this.mandiri = false});
  @override
  State<LayarRegistrasiWajah> createState() => _LayarRegistrasiWajahState();
}

class _LayarRegistrasiWajahState extends State<LayarRegistrasiWajah> {
  static const _urutan = [Pose.lurus, Pose.kiri, Pose.kanan];
  final _foto = <String>[];
  final _vektor = <List<double>>[];
  bool _aktif = true;
  String? _pesan;

  Pose get _pose => _urutan[_vektor.length];

  Future<void> _onFoto(String path) async {
    setState(() { _aktif = false; _pesan = 'Memproses foto ${_vektor.length + 1}…'; });
    final h = await PengenalWajah.i.dariFoto(path);
    if (!mounted) return;
    if (h == null) {
      setState(() { _pesan = 'Wajah tidak terbaca, ulangi.'; _aktif = true; });
      return;
    }
    if (_vektor.isNotEmpty && PengenalWajah.cosine(_vektor.first, h.vektor) < 0.45) {
      setState(() { _pesan = 'Foto tidak konsisten (orang berbeda?). Ulangi dari awal.'; _vektor.clear(); _foto.clear(); _aktif = true; });
      return;
    }
    _foto.add(path);
    _vektor.add(h.vektor);
    if (_vektor.length < _urutan.length) {
      setState(() { _pesan = null; _aktif = true; });
      return;
    }
    await _simpan();
  }

  Future<void> _simpan() async {
    final k = widget.karyawan;
    // Peringatan kalau wajah ini sangat mirip karyawan lain yang sudah terdaftar
    final lain = Map.of(DataKiosk.i.template)..remove(k.id);
    String? mirip;
    if (lain.isNotEmpty) {
      final c = cocokkan(_vektor.first, lain, minSkor: DataKiosk.i.minSkor, selisihMin: 0);
      if (c.karyawanId != null) mirip = DataKiosk.i.cari(c.karyawanId!)?.nama;
    }
    if (mirip != null && mounted) {
      final lanjut = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Wajah mirip karyawan lain'),
          content: Text('Wajah ini mirip dengan $mirip yang sudah terdaftar. Pastikan orang di depan kamera benar ${k.nama}.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Ulangi')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Benar, simpan')),
          ],
        ),
      );
      if (lanjut != true) {
        setState(() { _vektor.clear(); _foto.clear(); _aktif = true; _pesan = null; });
        return;
      }
    }
    setState(() => _pesan = 'Menyimpan ke server…');
    try {
      if (!await Sesi.pastikanLogin()) throw Exception('tidak tersambung ke server');
      final path = '${k.id}/daftar/${const Uuid().v4()}.jpg';
      await sb.storage.from(bucketFoto).upload(path, File(_foto.first));
      final template = {
        'model': PengenalWajah.namaModel,
        'vektor': _vektor.map((v) => v.map((x) => double.parse(x.toStringAsFixed(6))).toList()).toList(),
      };
      await sb.rpc('absen_daftar_wajah', params: {'p_karyawan': k.id, 'p_template': template, 'p_foto': path});
      final dir = await getApplicationDocumentsDirectory();
      final lokal = '${dir.path}/foto_daftar/${k.id}.jpg';
      await Directory('${dir.path}/foto_daftar').create(recursive: true);
      await File(_foto.first).copy(lokal);
      await DataKiosk.i.setelahRegistrasi(k.id, _vektor, path, lokal, terverifikasi: !widget.mandiri);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle, color: Colors.green, size: 48),
          title: Text('${k.nama} terdaftar'),
          content: Text(widget.mandiri
              ? 'Kamu sudah bisa absen dengan scan wajah. GL akan memverifikasi pendaftaran ini.'
              : 'Mulai sekarang cukup scan wajah di layar absen.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _pesan = 'Gagal menyimpan (butuh internet): $e'; _aktif = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final langkah = _vektor.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text('Registrasi: ${widget.karyawan.nama}')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: List.generate(3, (i) => Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              height: 8,
              decoration: BoxDecoration(color: i < langkah ? Colors.green : Colors.white24, borderRadius: BorderRadius.circular(4)),
            ),
          ))),
        ),
        Text('Foto ${langkah < 3 ? langkah + 1 : 3} dari 3', style: const TextStyle(color: Colors.white70)),
        Expanded(
          child: langkah < 3
              ? PemindaiWajah(aktif: _aktif, pose: _pose, wajibKedip: langkah == 0, onFoto: _onFoto)
              : const Center(child: CircularProgressIndicator()),
        ),
        if (_pesan != null)
          Container(
            width: double.infinity,
            color: Colors.amber.shade100,
            padding: const EdgeInsets.all(14),
            child: Text(_pesan!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
          ),
        if (!_aktif && _pesan != null && _pesan!.startsWith('Gagal'))
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(onPressed: _simpan, child: const Text('Coba simpan lagi')),
          ),
      ]),
    );
  }
}
