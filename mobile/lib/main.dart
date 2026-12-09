import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';
import 'layanan/antrean.dart';
import 'layanan/data_kiosk.dart';
import 'layanan/sesi.dart';
import 'layar/kiosk.dart';

/// Aplikasi kiosk absen nursery — TANPA LOGIN.
/// Pertama kali dibuka: HP minta disetujui sebagai kiosk → admin/GL
/// menyetujui di website. Setelah itu selalu langsung ke layar absen.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await initializeDateFormatting('id');
  await Antrean.i.muat();
  await DataKiosk.i.muatLokal();
  runApp(AplikasiAbsen(siap: await _siapkanSupabase()));
}

/// URL & key Supabase: dari --dart-define saat build, atau diisi sekali di
/// layar Pengaturan Awal lalu disimpan di HP.
Future<bool> _siapkanSupabase() async {
  final sp = await SharedPreferences.getInstance();
  final url = supabaseUrl.isNotEmpty ? supabaseUrl : sp.getString('sb_url');
  final key = supabaseKey.isNotEmpty ? supabaseKey : sp.getString('sb_key');
  if (url == null || key == null || url.isEmpty || key.isEmpty) return false;
  await Supabase.initialize(url: url, publishableKey: key);
  return true;
}

class AplikasiAbsen extends StatefulWidget {
  final bool siap;
  const AplikasiAbsen({super.key, required this.siap});
  @override
  State<AplikasiAbsen> createState() => _AplikasiAbsenState();
}

class _AplikasiAbsenState extends State<AplikasiAbsen> {
  late bool _siap = widget.siap;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Absen Reklamasi',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2E5A43)), useMaterial3: true),
        home: _siap
            ? const Gerbang()
            : LayarPengaturanAwal(onSelesai: () async {
                final ok = await _siapkanSupabase();
                setState(() => _siap = ok);
              }),
      );
}

/// Menentukan layar: kiosk sudah disetujui → layar absen;
/// belum → layar menunggu persetujuan (otomatis cek tiap 10 detik).
class Gerbang extends StatefulWidget {
  const Gerbang({super.key});
  @override
  State<Gerbang> createState() => _GerbangState();
}

class _GerbangState extends State<Gerbang> with WidgetsBindingObserver {
  StreamSubscription? _koneksi;
  Timer? _berkala;
  Timer? _cekStatus;
  String? _galat;
  String _deviceId = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _koneksi = Connectivity().onConnectivityChanged.listen((hasil) {
      if (!hasil.contains(ConnectivityResult.none)) _sinkron();
    });
    // Tiap 1 menit: kirim absen yang tertahan & segarkan data crew
    _berkala = Timer.periodic(const Duration(minutes: 1), (_) => _sinkron());
    Sesi.deviceId().then((d) => setState(() => _deviceId = d));
    _mulai();
  }

  Future<void> _mulai() async {
    if (DataKiosk.i.status != 'aktif') {
      try {
        await DataKiosk.i.minta();
        _galat = null;
      } catch (e) {
        _galat = 'Belum tersambung internet. Sambungkan internet untuk mendaftarkan HP ini.';
      }
    }
    await _sinkron();
    _cekStatus?.cancel();
    if (DataKiosk.i.status != 'aktif') {
      _cekStatus = Timer.periodic(const Duration(seconds: 10), (_) async {
        await _sinkron();
        if (DataKiosk.i.status == 'aktif') _cekStatus?.cancel();
      });
    }
  }

  Future<void> _sinkron() async {
    // Kirim absen dulu (paling penting), lalu segarkan data; galat satu tidak menghentikan yang lain
    try { await Antrean.i.kirim(); } catch (_) {}
    try { await DataKiosk.i.segarkan().timeout(const Duration(seconds: 30)); } catch (_) {}
    try { await Antrean.i.kirim(); } catch (_) {}
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _sinkron();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _koneksi?.cancel();
    _berkala?.cancel();
    _cekStatus?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (DataKiosk.i.status == 'aktif') return const LayarKiosk();
    final reset = DataKiosk.i.status == 'perlu_reset';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(reset ? Icons.restart_alt : Icons.hourglass_top, size: 72, color: const Color(0xFF2E5A43)),
              const SizedBox(height: 16),
              Text(reset ? 'HP ini perlu direset di website' : 'Menunggu persetujuan',
                  textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              Text(
                reset
                    ? 'Aplikasi dipasang ulang. Admin: buka website absen-rek.pages.dev → tab HP Kiosk → Hapus HP ini, lalu buka aplikasi lagi.'
                    : 'Admin: buka website absen-rek.pages.dev → tab HP Kiosk → Setujui HP ini.\nLayar absen terbuka otomatis setelah disetujui.',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
              const SizedBox(height: 20),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                decoration: BoxDecoration(color: Colors.grey.shade200, borderRadius: BorderRadius.circular(10)),
                child: Column(children: [
                  const Text('ID HP ini', style: TextStyle(color: Colors.grey)),
                  SelectableText(_deviceId, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, letterSpacing: 1)),
                ]),
              ),
              if (_galat != null) ...[
                const SizedBox(height: 16),
                Text(_galat!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.red)),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(onPressed: _mulai, icon: const Icon(Icons.refresh), label: const Text('Cek lagi')),
            ]),
          ),
        ),
      ),
    );
  }
}

class LayarPengaturanAwal extends StatefulWidget {
  final Future<void> Function() onSelesai;
  const LayarPengaturanAwal({super.key, required this.onSelesai});
  @override
  State<LayarPengaturanAwal> createState() => _LayarPengaturanAwalState();
}

class _LayarPengaturanAwalState extends State<LayarPengaturanAwal> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  String? _galat;

  Future<void> _simpan() async {
    final url = _url.text.trim();
    final key = _key.text.trim();
    if (!url.startsWith('https://') || key.length < 20) {
      setState(() => _galat = 'URL harus diawali https:// dan key harus lengkap.');
      return;
    }
    final sp = await SharedPreferences.getInstance();
    await sp.setString('sb_url', url);
    await sp.setString('sb_key', key);
    await widget.onSelesai();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pengaturan awal')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const Text('Isi sekali saja. Minta admin: Supabase → Settings → API.'),
          const SizedBox(height: 16),
          TextField(controller: _url, decoration: const InputDecoration(labelText: 'Project URL', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _key, maxLines: 3, decoration: const InputDecoration(labelText: 'Publishable key', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          if (_galat != null) Text(_galat!, style: const TextStyle(color: Colors.red)),
          FilledButton(onPressed: _simpan, child: const Text('Simpan')),
        ]),
      );
}
