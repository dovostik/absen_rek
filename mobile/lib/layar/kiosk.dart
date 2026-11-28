import 'dart:async';
import 'dart:io';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../config.dart';
import '../layanan/antrean.dart';
import '../layanan/data_kiosk.dart';
import '../layanan/sesi.dart';
import '../layanan/wajah.dart';
import 'pemindai.dart';
import 'registrasi.dart';
import 'widget.dart';

/// Kiosk absen nursery: buka aplikasi → scan wajah → otomatis dikenali →
/// tampil foto, nama, tanggal & jam. Masuk/pulang ditentukan otomatis.
class LayarKiosk extends StatefulWidget {
  final String namaAkun;
  final VoidCallback onKeluar;
  const LayarKiosk({super.key, required this.namaAkun, required this.onKeluar});

  @override
  State<LayarKiosk> createState() => _LayarKioskState();
}

class _HasilScan {
  final KaryawanKiosk? karyawan;
  final String fotoScan;
  final String judul; // ABSEN MASUK / ABSEN PULANG / ...
  final Color warna;
  final DateTime waktu;
  final String? keterangan;
  final List<double>? vektor;
  _HasilScan({this.karyawan, required this.fotoScan, required this.judul, required this.warna,
      required this.waktu, this.keterangan, this.vektor});
}

class _LayarKioskState extends State<LayarKiosk> {
  bool _aktif = true;
  _HasilScan? _hasil;
  Timer? _tutupHasil;
  Timer? _jam;
  DateTime _sekarang = DateTime.now();
  bool _kameraLepas = false; // kamera dilepas saat pindah ke layar lain
  bool _izinGpsSelesai = false; // kamera baru dinyalakan setelah dialog izin GPS selesai

  @override
  void initState() {
    super.initState();
    _jam = Timer.periodic(const Duration(seconds: 1), (_) => setState(() => _sekarang = GpsKiosk.i.sekarang));
    WakelockPlus.enable().catchError((_) {}); // layar kiosk tetap menyala
    _siapkan();
  }

  Future<void> _siapkan() async {
    await DataKiosk.i.muatLokal();
    if (mounted) setState(() {});
    unawaited(PengenalWajah.i.siapkan());
    // Minta izin satu per satu: GPS dulu, setelah selesai baru kamera.
    await GpsKiosk.i.mulai();
    if (mounted) setState(() => _izinGpsSelesai = true);
    await DataKiosk.i.segarkan();
    await Antrean.i.kirim();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WakelockPlus.disable().catchError((_) {});
    _jam?.cancel();
    _tutupHasil?.cancel();
    super.dispose();
  }

  String _wib(DateTime utc) => DateFormat('HH:mm').format(utc.toUtc().add(offsetWib));
  String get _hariIni => GpsKiosk.i.sekarang.add(offsetWib).toIso8601String().substring(0, 10);

  // ---------------- scan ----------------
  Future<void> _onFoto(String path) async {
    setState(() => _aktif = false);
    final waktu = GpsKiosk.i.sekarang;
    final h = await PengenalWajah.i.dariFoto(path);
    if (h == null) {
      return _tampil(_HasilScan(fotoScan: path, judul: 'Wajah tidak terbaca', warna: Colors.grey.shade700,
          waktu: waktu, keterangan: 'Coba lagi, wajah lurus ke kamera & cahaya cukup.'), detik: 3);
    }
    final c = cocokkan(h.vektor, DataKiosk.i.template, minSkor: DataKiosk.i.minSkor, selisihMin: DataKiosk.i.selisihMin);
    if (c.karyawanId == null) {
      return _tampil(_HasilScan(fotoScan: path, judul: 'Wajah tidak dikenali', warna: Colors.red.shade700,
          waktu: waktu, vektor: h.vektor,
          keterangan: 'Belum registrasi? Minta GL meregistrasi wajah di menu. (skor ${c.skor.toStringAsFixed(2)})'), detik: 8);
    }
    await _catat(DataKiosk.i.cari(c.karyawanId!)!, path, h.vektor, waktu);
  }

  /// Masuk/pulang otomatis: belum masuk hari ini → MASUK;
  /// sudah masuk < 60 menit lalu → abaikan; selain itu → PULANG.
  Future<void> _catat(KaryawanKiosk k, String foto, List<double> vektor, DateTime waktu) async {
    final hariIni = Antrean.i.semua.where((e) =>
        e.karyawanId == k.id && e.tanggalWib == _hariIni && e.status != 'gagal' && !(e.status == 'terkirim' && e.diterima == false));
    final masuk = hariIni.where((e) => e.jenis == 'masuk').toList();
    final pulang = hariIni.where((e) => e.jenis == 'pulang').toList();
    if (masuk.isNotEmpty && waktu.difference(masuk.last.waktuGps).inMinutes < 60) {
      return _tampil(_HasilScan(karyawan: k, fotoScan: foto, judul: 'Sudah absen masuk', warna: Colors.blueGrey,
          waktu: masuk.last.waktuGps, keterangan: 'Absen pulang bisa dilakukan nanti.'));
    }
    if (pulang.isNotEmpty && waktu.difference(pulang.first.waktuGps).inMinutes < 30) {
      return _tampil(_HasilScan(karyawan: k, fotoScan: foto, judul: 'Sudah absen pulang', warna: Colors.blueGrey,
          waktu: pulang.first.waktuGps));
    }
    final jenis = masuk.isEmpty ? 'masuk' : 'pulang';
    await _kirim(k, jenis, foto, vektor, waktu);
  }

  Future<void> _kirim(KaryawanKiosk k, String jenis, String foto, List<double> vektor, DateTime waktu) async {
    final pos = GpsKiosk.i.terakhir;
    if (pos == null) {
      return _tampil(_HasilScan(karyawan: k, fotoScan: foto, judul: 'GPS belum siap', warna: Colors.orange.shade800,
          waktu: waktu, keterangan: GpsKiosk.i.galat ?? 'Tunggu sinyal GPS lalu scan lagi.'), detik: 4);
    }
    final clientId = const Uuid().v4();
    final dir = await getApplicationDocumentsDirectory();
    await Directory('${dir.path}/foto_absen').create(recursive: true);
    final lokal = '${dir.path}/foto_absen/$clientId.jpg';
    await File(foto).copy(lokal);
    final item = ItemAbsen(
      clientId: clientId,
      karyawanId: k.id,
      karyawanNama: k.nama,
      jenis: jenis,
      fotoLokal: lokal,
      payload: {
        'client_id': clientId,
        'karyawan_id': k.id,
        'jenis': jenis,
        'lat': pos.latitude,
        'lon': pos.longitude,
        'akurasi_m': double.parse(pos.accuracy.toStringAsFixed(1)),
        'waktu_gps': waktu.toIso8601String(),
        'waktu_hp': DateTime.now().toUtc().toIso8601String(),
        'mock': pos.isMocked,
        'liveness_ok': true,
        'device_id': await Sesi.deviceId(),
        'embedding': vektor.map((x) => double.parse(x.toStringAsFixed(6))).toList(),
      },
    );
    await Antrean.i.tambah(item);
    // Tampilkan hasil segera; pengiriman berjalan di belakang
    final telat = jenis == 'masuk' ? DataKiosk.i.hitungTelat(waktu) : 0;
    final teksTelat = telat > 0 ? 'TERLAMBAT $telat MENIT\n' : '';
    _tampil(_HasilScan(karyawan: k, fotoScan: lokal, judul: jenis == 'masuk' ? 'ABSEN MASUK' : 'ABSEN PULANG',
        warna: jenis == 'masuk' ? (telat > 0 ? Colors.amber.shade900 : Colors.green.shade700) : Colors.orange.shade800,
        waktu: waktu, keterangan: '${teksTelat}Mengirim…'));
    await Antrean.i.kirim();
    if (!mounted || _hasil?.karyawan?.id != k.id) return;
    final hanyaVerifikasi = item.diterima == false && item.alasan.every((a) => a == 'wajah_belum_diverifikasi');
    final ket = teksTelat + (item.status == 'menunggu'
        ? 'Tersimpan di HP — terkirim otomatis saat ada sinyal'
        : item.status == 'gagal'
            ? 'Gagal: ${item.pesan}'
            : item.diterima == true
                ? 'Tercatat ✓'
                : hanyaVerifikasi
                    ? 'Tercatat — wajah baru, menunggu verifikasi GL'
                    : 'DITOLAK: ${item.alasan.map(teksAlasan).join(', ')}');
    setState(() => _hasil = _HasilScan(karyawan: k, fotoScan: lokal, judul: _hasil!.judul,
        warna: item.diterima == false && !hanyaVerifikasi ? Colors.red.shade700 : _hasil!.warna,
        waktu: waktu, keterangan: ket));
  }

  void _tampil(_HasilScan h, {int detik = 6}) {
    _tutupHasil?.cancel();
    setState(() => _hasil = h);
    _tutupHasil = Timer(Duration(seconds: detik), _tutup);
  }

  void _tutup() {
    _tutupHasil?.cancel();
    if (!mounted) return;
    setState(() { _hasil = null; _aktif = true; });
  }

  Future<void> _pilihManual(_HasilScan h) async {
    _tutupHasil?.cancel();
    final k = await showDialog<KaryawanKiosk>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Pilih nama'),
        children: DataKiosk.i.karyawan
            .map((k) => SimpleDialogOption(onPressed: () => Navigator.pop(c, k), child: Text(k.nama, style: const TextStyle(fontSize: 18))))
            .toList(),
      ),
    );
    if (k == null) return _tutup();
    // Tetap dikirim dengan vektor wajah → server menilai kemiripan, GL melihat fotonya
    await _catat(k, h.fotoScan, h.vektor ?? const [], h.waktu);
  }

  // ---------------- menu ----------------
  /// Minta PIN pengawas (dicek di HP, jalan offline).
  Future<bool> _mintaPin() async {
    final ctrl = TextEditingController();
    final pin = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('PIN pengawas'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 8,
          decoration: const InputDecoration(hintText: 'Masukkan PIN'),
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('OK')),
        ],
      ),
    );
    if (pin == null) return false;
    final ok = DataKiosk.i.cekPin(pin.trim());
    if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('PIN salah')));
    return ok;
  }

  Future<void> _menu() async {
    setState(() => _aktif = false);
    final adaBelum = DataKiosk.i.karyawan.any((k) => !k.terdaftar);
    final pilih = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.person_add),
              title: const Text('Daftar wajah (karyawan baru)'),
              subtitle: Text(adaBelum ? 'Untuk yang belum terdaftar — diverifikasi GL' : 'Semua karyawan sudah terdaftar'),
              enabled: adaBelum,
              onTap: () => Navigator.pop(c, 'mandiri'),
            ),
            ListTile(leading: const Icon(Icons.today), title: const Text('Absen hari ini'), onTap: () => Navigator.pop(c, 'riwayat')),
            ListTile(leading: const Icon(Icons.sync), title: const Text('Muat ulang data & kirim antrean'), onTap: () => Navigator.pop(c, 'sync')),
            const Divider(),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Align(alignment: Alignment.centerLeft, child: Text('Pengawas (butuh PIN)', style: TextStyle(color: Colors.grey))),
            ),
            ListTile(leading: const Icon(Icons.face_retouching_natural), title: const Text('Registrasi / ulang wajah siapa saja'), onTap: () => Navigator.pop(c, 'reg')),
            if (DataKiosk.i.kioskTerdaftar != true)
              ListTile(leading: const Icon(Icons.phone_android), title: const Text('Daftarkan HP ini sebagai kiosk'), onTap: () => Navigator.pop(c, 'kiosk')),
            ListTile(leading: const Icon(Icons.logout), title: Text('Ganti akun kiosk (${widget.namaAkun})'), onTap: () => Navigator.pop(c, 'keluar')),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    if (const ['reg', 'kiosk', 'keluar'].contains(pilih) && !await _mintaPin()) {
      if (mounted) setState(() => _aktif = true);
      return;
    }
    if (!mounted) return;
    if (pilih == 'reg' || pilih == 'riwayat' || pilih == 'mandiri') setState(() => _kameraLepas = true);
    switch (pilih) {
      case 'mandiri':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi(mandiri: true)));
      case 'reg':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi()));
      case 'riwayat':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => _LayarRiwayat(hari: _hariIni)));
      case 'sync':
        final ok = await DataKiosk.i.segarkan();
        await Antrean.i.kirim();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Data diperbarui' : 'Offline — memakai data tersimpan')));
      case 'kiosk':
        await _daftarKiosk();
      case 'keluar':
        widget.onKeluar();
        return;
    }
    if (mounted) setState(() { _aktif = true; _kameraLepas = false; });
  }

  Future<void> _daftarKiosk() async {
    final ctrl = TextEditingController(text: 'Kiosk Nursery');
    final nama = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Daftarkan HP kiosk'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: 'Nama kiosk')),
        actions: [FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Daftarkan'))],
      ),
    );
    if (nama == null || nama.isEmpty) return;
    try {
      await DataKiosk.i.daftarkanKiosk(nama);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('HP terdaftar sebagai kiosk')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Gagal: $e')));
    }
  }

  // ---------------- tampilan ----------------
  @override
  Widget build(BuildContext context) {
    final belumAdaWajah = DataKiosk.i.template.isEmpty;
    final peringatan = DataKiosk.i.kioskTerdaftar == false
        ? 'HP ini belum terdaftar sebagai kiosk → Menu → Daftarkan HP ini (PIN)'
        : DataKiosk.i.tersambung == false && Antrean.i.jumlahMenunggu > 0
            ? 'Belum tersambung server — absen tersimpan di HP & terkirim otomatis nanti'
            : GpsKiosk.i.galat ?? (GpsKiosk.i.terakhir == null ? 'Menunggu sinyal GPS…' : null);
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(children: [
          Container(
            color: const Color(0xFF1F3B2D),
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(DateFormat('EEEE, d MMMM y', 'id').format(_sekarang.toUtc().add(offsetWib)),
                      style: const TextStyle(color: Colors.white70)),
                  Text('${DateFormat('HH:mm:ss').format(_sekarang.toUtc().add(offsetWib))} WIB',
                      style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold)),
                ]),
              ),
              ListenableBuilder(
                listenable: Antrean.i,
                builder: (_, _) => Antrean.i.jumlahMenunggu == 0
                    ? const Icon(Icons.cloud_done, color: Colors.white54)
                    : Chip(avatar: const Icon(Icons.cloud_off, size: 18), label: Text('${Antrean.i.jumlahMenunggu}')),
              ),
              IconButton(onPressed: _menu, icon: const Icon(Icons.menu, color: Colors.white, size: 30)),
            ]),
          ),
          if (peringatan != null)
            Container(
              width: double.infinity,
              color: Colors.amber,
              padding: const EdgeInsets.all(10),
              child: Text(peringatan, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          Expanded(
            child: Stack(children: [
              if (!_izinGpsSelesai || _kameraLepas)
                const Center(child: CircularProgressIndicator())
              else if (belumAdaWajah)
                _ajakRegistrasi()
              else
                PemindaiWajah(aktif: _aktif && _hasil == null, onFoto: _onFoto),
              if (_hasil != null) Positioned.fill(child: _kartuHasil(_hasil!)),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _ajakRegistrasi() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.face_retouching_natural, color: Colors.white70, size: 80),
            const SizedBox(height: 16),
            const Text('Belum ada wajah karyawan yang terdaftar.\nScan absen aktif setelah minimal satu wajah diregistrasi.',
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 18)),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(260, 56)),
              onPressed: () async {
                setState(() => _kameraLepas = true);
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi(mandiri: true)));
                if (mounted) setState(() => _kameraLepas = false);
              },
              icon: const Icon(Icons.person_add),
              label: const Text('Registrasi wajah sekarang', style: TextStyle(fontSize: 18)),
            ),
          ]),
        ),
      );

  Widget _kartuHasil(_HasilScan h) {
    final fotoDaftar = h.karyawan?.fotoLokal;
    final foto = fotoDaftar != null && File(fotoDaftar).existsSync() ? fotoDaftar : h.fotoScan;
    return GestureDetector(
      onTap: _tutup,
      child: Container(
        color: h.warna,
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(h.judul, textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800, letterSpacing: 1)),
          const SizedBox(height: 20),
          CircleAvatar(radius: 96, backgroundColor: Colors.white, child: CircleAvatar(radius: 90, backgroundImage: FileImage(File(foto)))),
          const SizedBox(height: 20),
          if (h.karyawan != null) ...[
            Text(h.karyawan!.nama, textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold)),
            Text('${h.karyawan!.jabatan} · ${h.karyawan!.kategori}', style: const TextStyle(color: Colors.white70, fontSize: 16)),
          ],
          const SizedBox(height: 16),
          Text(DateFormat('EEEE, d MMMM y', 'id').format(h.waktu.toUtc().add(offsetWib)),
              style: const TextStyle(color: Colors.white, fontSize: 20)),
          Text('${_wib(h.waktu)} WIB', style: const TextStyle(color: Colors.white, fontSize: 48, fontWeight: FontWeight.w800)),
          if (h.keterangan != null) ...[
            const SizedBox(height: 12),
            Text(h.keterangan!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 16)),
          ],
          if (h.karyawan == null && h.vektor != null) ...[
            const SizedBox(height: 20),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: Colors.white)),
              onPressed: () => _pilihManual(h),
              child: const Text('Pilih nama (diperiksa GL)'),
            ),
          ],
        ]),
      ),
    );
  }
}

class _LayarRiwayat extends StatelessWidget {
  final String hari;
  const _LayarRiwayat({required this.hari});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Absen hari ini')),
        body: ListenableBuilder(
          listenable: Antrean.i,
          builder: (_, _) {
            final hariIni = Antrean.i.semua.where((e) => e.tanggalWib == hari).toList();
            if (hariIni.isEmpty) return const Center(child: Text('Belum ada absen hari ini.'));
            return ListView(padding: const EdgeInsets.all(12), children: [
              const StatusAntrean(),
              ...hariIni.map((e) => BarisRiwayat(item: e, tampilNama: true)),
            ]);
          },
        ),
      );
}
