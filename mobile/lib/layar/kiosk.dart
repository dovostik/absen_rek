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
import 'rekap_crew.dart';
import 'widget.dart';

/// Kiosk absen nursery: tekan IN (masuk) atau OUT (pulang) → scan wajah →
/// otomatis dikenali → tampil foto, nama, tanggal & jam.
/// Di bawahnya tombol Registrasi wajah untuk crew baru.
class LayarKiosk extends StatefulWidget {
  const LayarKiosk({super.key});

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
  String? _mode; // 'masuk' (IN) / 'pulang' (OUT) — null = menunggu tombol ditekan
  Timer? _batasMode;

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
    _batasMode?.cancel();
    super.dispose();
  }

  String _wib(DateTime utc) => DateFormat('HH:mm').format(utc.toUtc().add(offsetWib));
  String get _hariIni => GpsKiosk.i.sekarang.add(offsetWib).toIso8601String().substring(0, 10);

  // ---------------- tombol IN / OUT ----------------
  void _pilihMode(String jenis) {
    _batasMode?.cancel();
    setState(() { _mode = jenis; _aktif = true; });
    // Kalau 30 detik tidak ada wajah, kembali menunggu tombol
    _batasMode = Timer(const Duration(seconds: 30), () {
      if (mounted && _hasil == null && _aktif) setState(() => _mode = null);
    });
  }

  // ---------------- scan ----------------
  Future<void> _onFoto(String path) async {
    if (_mode == null) return;
    _batasMode?.cancel();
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
          waktu: waktu, vektor: _mode == 'rekap' ? null : h.vektor,
          keterangan: 'Belum registrasi? Minta GL meregistrasi wajah di menu. (skor ${c.skor.toStringAsFixed(2)})'), detik: 8);
    }
    final k = DataKiosk.i.cari(c.karyawanId!)!;
    if (_mode == 'rekap') return _bukaRekap(k);
    await _catat(k, path, h.vektor, waktu);
  }

  /// Rekapan hanya untuk wajah sendiri: dibuka setelah wajah dikenali
  Future<void> _bukaRekap(KaryawanKiosk k) async {
    setState(() { _mode = null; _kameraLepas = true; });
    await Navigator.push(context, MaterialPageRoute(builder: (_) => LayarRekapCrew(karyawan: k)));
    if (mounted) setState(() { _kameraLepas = false; _aktif = true; });
  }

  /// Jenis absen sesuai tombol yang ditekan (IN = masuk, OUT = pulang).
  /// IN dua kali di hari yang sama ditolak; OUT berulang < 30 menit diabaikan.
  Future<void> _catat(KaryawanKiosk k, String foto, List<double> vektor, DateTime waktu) async {
    final jenis = _mode ?? 'masuk';
    final hariIni = Antrean.i.semua.where((e) =>
        e.karyawanId == k.id && e.tanggalWib == _hariIni && e.status != 'gagal' && !(e.status == 'terkirim' && e.diterima == false));
    final masuk = hariIni.where((e) => e.jenis == 'masuk').toList();
    final pulang = hariIni.where((e) => e.jenis == 'pulang').toList();
    if (jenis == 'masuk' && masuk.isNotEmpty) {
      return _tampil(_HasilScan(karyawan: k, fotoScan: foto, judul: 'Sudah absen IN', warna: Colors.blueGrey,
          waktu: masuk.first.waktuGps, keterangan: 'Absen masuk hari ini sudah tercatat jam ${_wib(masuk.first.waktuGps)}.\nUntuk pulang tekan OUT.'));
    }
    if (jenis == 'pulang' && pulang.isNotEmpty && waktu.difference(pulang.last.waktuGps).inMinutes < 30) {
      return _tampil(_HasilScan(karyawan: k, fotoScan: foto, judul: 'Sudah absen OUT', warna: Colors.blueGrey,
          waktu: pulang.last.waktuGps));
    }
    await _kirim(k, jenis, foto, vektor, waktu,
        catatan: jenis == 'pulang' && masuk.isEmpty ? 'Belum ada absen IN hari ini\n' : '');
  }

  Future<void> _kirim(KaryawanKiosk k, String jenis, String foto, List<double> vektor, DateTime waktu, {String catatan = ''}) async {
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
    final cepat = jenis == 'pulang' ? DataKiosk.i.hitungPulangCepat(waktu) : 0;
    final teksTelat = catatan + (telat > 0
        ? 'TERLAMBAT $telat MENIT\n'
        : cepat > 0
            ? 'PULANG LEBIH AWAL $cepat MENIT\n'
            : '');
    _tampil(_HasilScan(karyawan: k, fotoScan: lokal, judul: jenis == 'masuk' ? 'IN · ABSEN MASUK' : 'OUT · ABSEN PULANG',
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
    _batasMode?.cancel();
    setState(() { _hasil = null; _aktif = true; _mode = null; });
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
  Future<void> _bukaBelumTerkirim() async {
    _batasMode?.cancel();
    setState(() { _mode = null; _aktif = false; });
    Antrean.i.kirim();
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const _LayarBelumTerkirim()));
    if (mounted) setState(() => _aktif = true);
  }

  Future<void> _menu() async {
    _batasMode?.cancel();
    setState(() { _aktif = false; _mode = null; });
    final adaBelum = DataKiosk.i.karyawan.any((k) => !k.terdaftar);
    final dev = await Sesi.deviceId();
    if (!mounted) return;
    final pilih = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: const Icon(Icons.person_add),
              title: const Text('Daftar wajah (crew baru)', style: TextStyle(fontSize: 18)),
              subtitle: Text(adaBelum ? 'Untuk yang belum terdaftar' : 'Semua crew sudah terdaftar'),
              enabled: adaBelum,
              onTap: () => Navigator.pop(c, 'daftar'),
            ),
            ListTile(leading: const Icon(Icons.today), title: const Text('Absen hari ini'), onTap: () => Navigator.pop(c, 'riwayat')),
            ListTile(leading: const Icon(Icons.sync), title: const Text('Muat ulang data & kirim'), onTap: () => Navigator.pop(c, 'sync')),
            const Divider(),
            ListTile(
              dense: true,
              title: Text(DataKiosk.i.namaKiosk.isEmpty ? 'Kiosk' : DataKiosk.i.namaKiosk),
              subtitle: Text('ID HP: $dev\nPengaturan, verifikasi wajah & persetujuan ada di website absen-rek.pages.dev'),
            ),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    if (pilih == 'daftar' || pilih == 'riwayat') setState(() => _kameraLepas = true);
    switch (pilih) {
      case 'daftar':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi()));
      case 'riwayat':
        await Navigator.push(context, MaterialPageRoute(builder: (_) => _LayarRiwayat(hari: _hariIni)));
      case 'sync':
        final ok = await DataKiosk.i.segarkan();
        await Antrean.i.kirim();
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? 'Data diperbarui' : 'Offline — memakai data tersimpan')));
    }
    if (mounted) setState(() { _aktif = true; _kameraLepas = false; });
  }

  // ---------------- tampilan ----------------
  @override
  Widget build(BuildContext context) {
    final belumAdaWajah = DataKiosk.i.template.isEmpty;
    final peringatan = DataKiosk.i.status != 'aktif'
        ? 'HP ini dinonaktifkan / belum disetujui di website — absen disimpan dulu di HP'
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
                    : Chip(avatar: const Icon(Icons.cloud_upload, size: 18), label: Text('${Antrean.i.jumlahMenunggu}')),
              ),
              IconButton(onPressed: _menu, icon: const Icon(Icons.menu, color: Colors.white, size: 30)),
            ]),
          ),
          // Absen yang tersimpan di HP & belum sampai server: selalu terlihat sampai terkirim
          ListenableBuilder(
            listenable: Antrean.i,
            builder: (_, _) {
              final n = Antrean.i.jumlahMenunggu;
              if (n == 0) return const SizedBox.shrink();
              return Material(
                color: const Color(0xFFFFE0B2),
                child: InkWell(
                  onTap: () => _bukaBelumTerkirim(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(children: [
                      Antrean.i.sedangKirim
                          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
                          : const Icon(Icons.save, color: Color(0xFFE65100)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('$n absen tersimpan aman di HP, belum terkirim ke server. '
                            'Terkirim otomatis saat ada internet — ketuk untuk lihat.',
                            style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF5D2E00))),
                      ),
                    ]),
                  ),
                ),
              );
            },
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
                PemindaiWajah(
                  aktif: _mode != null && _aktif && _hasil == null,
                  teksJeda: _mode == null && _hasil == null ? 'Tekan IN untuk masuk, OUT untuk pulang,\natau REKAPAN untuk lihat kehadiran' : null,
                  onFoto: _onFoto,
                ),
              if (_mode != null && _hasil == null && _aktif)
                Positioned(
                  top: 12, left: 0, right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      decoration: BoxDecoration(color: _mode == 'masuk' ? _warnaIn : _mode == 'pulang' ? _warnaOut : _warnaRekap, borderRadius: BorderRadius.circular(24)),
                      child: Text(_mode == 'masuk' ? 'IN · scan wajah untuk MASUK'
                          : _mode == 'pulang' ? 'OUT · scan wajah untuk PULANG' : 'REKAPAN · scan wajah Anda',
                          style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ),
              if (_hasil != null) Positioned.fill(child: _kartuHasil(_hasil!)),
            ]),
          ),
          if (_izinGpsSelesai && !belumAdaWajah) _panelTombol(),
        ]),
      ),
    );
  }

  static const _warnaIn = Color(0xFF2E7D32);
  static const _warnaOut = Color(0xFFE65100);
  static const _warnaRekap = Color(0xFF1565C0);

  /// Tombol IN (kiri bawah), OUT (kanan bawah), lalu Registrasi wajah di bawahnya.
  Widget _panelTombol() {
    final terkunci = _hasil != null || !_aktif && _mode != null;
    Widget tombol(String jenis, String label, String sub, IconData ikon, Color warna) {
      final dipilih = _mode == jenis;
      return Expanded(
        child: SizedBox(
          height: 84,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: warna,
              disabledBackgroundColor: warna.withValues(alpha: .45),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: dipilih ? const BorderSide(color: Colors.white, width: 4) : BorderSide.none,
              ),
            ),
            onPressed: terkunci ? null : () => _pilihMode(jenis),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(ikon, size: 34, color: Colors.white),
              const SizedBox(width: 10),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Text(label, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Colors.white)),
                Text(sub, style: const TextStyle(fontSize: 13, color: Colors.white70)),
              ]),
            ]),
          ),
        ),
      );
    }

    return Container(
      color: Colors.black,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          tombol('masuk', 'IN', 'Masuk kerja', Icons.login, _warnaIn),
          const SizedBox(width: 12),
          tombol('pulang', 'OUT', 'Pulang', Icons.logout, _warnaOut),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white54, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: terkunci ? null : _bukaRegistrasi,
                icon: const Icon(Icons.person_add),
                label: const Text('Registrasi wajah', style: TextStyle(fontSize: 16)),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 52,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _warnaRekap,
                  disabledBackgroundColor: _warnaRekap.withValues(alpha: .45),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: _mode == 'rekap' ? const BorderSide(color: Colors.white, width: 3) : BorderSide.none,
                  ),
                ),
                onPressed: terkunci ? null : () => _pilihMode('rekap'),
                icon: const Icon(Icons.calendar_month, color: Colors.white),
                label: const Text('Rekapan', style: TextStyle(fontSize: 16, color: Colors.white)),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  Future<void> _bukaRegistrasi() async {
    _batasMode?.cancel();
    setState(() { _mode = null; _kameraLepas = true; });
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi()));
    await DataKiosk.i.segarkan();
    if (mounted) setState(() { _kameraLepas = false; _aktif = true; });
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
                await Navigator.push(context, MaterialPageRoute(builder: (_) => const LayarDaftarRegistrasi()));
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

class _LayarBelumTerkirim extends StatelessWidget {
  const _LayarBelumTerkirim();
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Absen belum terkirim')),
        body: ListenableBuilder(
          listenable: Antrean.i,
          builder: (_, _) {
            final daftar = Antrean.i.belumTerkirim;
            if (daftar.isEmpty) {
              return const Center(child: Text('Semua absen sudah terkirim ke server ✓', style: TextStyle(fontSize: 18)));
            }
            return ListView(padding: const EdgeInsets.all(12), children: [
              const Card(
                color: Color(0xFFFFF3E0),
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Absen di bawah ini sudah tercatat dan tersimpan di HP ini (jam & foto saat absen). '
                      'Data tidak akan hilang dan dikirim otomatis begitu ada internet.\n'
                      'Jangan uninstall aplikasi atau hapus data aplikasi sebelum semuanya terkirim.'),
                ),
              ),
              const StatusAntrean(),
              ...daftar.map((e) => BarisRiwayat(item: e, tampilNama: true)),
            ]);
          },
        ),
      );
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
