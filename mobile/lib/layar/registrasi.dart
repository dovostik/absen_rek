import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../config.dart';
import '../layanan/data_kiosk.dart';
import '../layanan/sesi.dart';
import '../layanan/wajah.dart';
import 'pemindai.dart';

/// Daftar wajah mandiri: crew memilih namanya sendiri (hanya nama yang belum
/// punya wajah). Hasilnya langsung bisa dipakai absen, lalu diverifikasi GL
/// di website. Wajah yang salah dihapus GL di website → daftar ulang di sini.
class LayarDaftarRegistrasi extends StatelessWidget {
  const LayarDaftarRegistrasi({super.key});

  @override
  Widget build(BuildContext context) {
    final daftar = DataKiosk.i.karyawan.where((k) => !k.terdaftar).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Daftar wajah — pilih namamu')),
      body: daftar.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Semua crew sudah terdaftar.\nKalau namamu tidak ada, hubungi admin.',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 18)),
              ),
            )
          : ListView.separated(
              itemCount: daftar.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final k = daftar[i];
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                  leading: CircleAvatar(radius: 24, child: Text(k.nama.substring(0, 1), style: const TextStyle(fontSize: 20))),
                  title: Text(k.nama, style: const TextStyle(fontSize: 20)),
                  subtitle: Text('${k.kategori} · ${k.jabatan}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final ok = await Navigator.push<bool>(
                        context, MaterialPageRoute(builder: (_) => LayarRegistrasiWajah(karyawan: k)));
                    if (ok == true && context.mounted) Navigator.pop(context);
                  },
                );
              },
            ),
    );
  }
}

/// Ambil 3 foto (lurus, toleh ke satu sisi, toleh ke sisi lain) → 3 vektor wajah.
class LayarRegistrasiWajah extends StatefulWidget {
  final KaryawanKiosk karyawan;
  const LayarRegistrasiWajah({super.key, required this.karyawan});
  @override
  State<LayarRegistrasiWajah> createState() => _LayarRegistrasiWajahState();
}

class _LayarRegistrasiWajahState extends State<LayarRegistrasiWajah> {
  static const _urutan = [Pose.lurus, Pose.kiri, Pose.kanan];
  final _foto = <String>[];
  final _vektor = <List<double>>[];
  bool _aktif = true;
  bool _gagalSimpan = false;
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
    // Tolak kalau wajah ini sudah terdaftar atas nama crew lain
    final lain = Map.of(DataKiosk.i.template)..remove(k.id);
    if (lain.isNotEmpty) {
      final c = cocokkan(_vektor.first, lain, minSkor: DataKiosk.i.minSkor, selisihMin: 0);
      if (c.karyawanId != null) {
        final nama = DataKiosk.i.cari(c.karyawanId!)?.nama ?? '-';
        setState(() {
          _pesan = 'Wajah ini sudah terdaftar sebagai $nama. Satu orang hanya boleh satu nama.';
          _vektor.clear(); _foto.clear(); _aktif = false; _gagalSimpan = false;
        });
        return;
      }
    }
    setState(() { _pesan = 'Menyimpan ke server…'; _gagalSimpan = false; });
    try {
      final id = await Sesi.identitas();
      final path = 'kiosk/${id['p_device']}/daftar/${k.id}/${const Uuid().v4()}.jpg';
      await sb.storage.from(bucketFoto).upload(path, File(_foto.first));
      final template = {
        'model': PengenalWajah.namaModel,
        'vektor': _vektor.map((v) => v.map((x) => double.parse(x.toStringAsFixed(6))).toList()).toList(),
      };
      await sb.rpc('absen_kiosk_daftar_wajah', params: {
        ...id, 'p_karyawan': k.id, 'p_template': template, 'p_foto': path,
      });
      final dir = await getApplicationDocumentsDirectory();
      await Directory('${dir.path}/foto_daftar').create(recursive: true);
      final lokal = '${dir.path}/foto_daftar/${k.id}.jpg';
      await File(_foto.first).copy(lokal);
      await DataKiosk.i.setelahRegistrasi(k.id, _vektor, path, lokal);
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.check_circle, color: Colors.green, size: 56),
          title: Text('${k.nama} terdaftar'),
          content: const Text('Sekarang kamu bisa absen dengan scan wajah.\nGL akan memeriksa pendaftaran ini di website.',
              style: TextStyle(fontSize: 16)),
          actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _gagalSimpan = true;
          _aktif = false;
          _pesan = '$e'.contains('sudah terdaftar')
              ? 'Nama ini sudah punya wajah. Minta GL menghapusnya di website kalau mau daftar ulang.'
              : 'Gagal menyimpan — pastikan ada internet. ($e)';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final langkah = _vektor.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text('Daftar wajah: ${widget.karyawan.nama}')),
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
        if (_gagalSimpan)
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(onPressed: _simpan, child: const Text('Coba simpan lagi')),
          ),
      ]),
    );
  }
}
