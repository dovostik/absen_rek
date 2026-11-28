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
import 'layar/beranda.dart';
import 'layar/kiosk.dart';
import 'layar/login.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await initializeDateFormatting('id');
  await Antrean.i.muat();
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
        home: _siap ? const Akar() : LayarPengaturanAwal(onSelesai: () async {
          final ok = await _siapkanSupabase();
          setState(() => _siap = ok);
        }),
      );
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
          TextField(controller: _url, decoration: const InputDecoration(labelText: 'Project URL', hintText: 'https://xxxx.supabase.co', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _key, maxLines: 3, decoration: const InputDecoration(labelText: 'Publishable / anon key', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          if (_galat != null) Text(_galat!, style: const TextStyle(color: Colors.red)),
          FilledButton(onPressed: _simpan, child: const Text('Simpan')),
        ]),
      );
}

/// Menentukan layar sesuai status login & peran, plus kirim antrean
/// otomatis setiap ada internet / aplikasi dibuka lagi.
class Akar extends StatefulWidget {
  const Akar({super.key});
  @override
  State<Akar> createState() => _AkarState();
}

class _AkarState extends State<Akar> with WidgetsBindingObserver {
  Profil? _profil;
  String? _akunKiosk; // terisi = HP ini kiosk → selalu langsung ke layar absen
  bool _memuat = true;
  StreamSubscription? _koneksi;
  Timer? _berkala;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _koneksi = Connectivity().onConnectivityChanged.listen((hasil) {
      if (!hasil.contains(ConnectivityResult.none)) Antrean.i.kirim();
    });
    _berkala = Timer.periodic(const Duration(minutes: 3), (_) => Antrean.i.kirim());
    _muatProfil();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) Antrean.i.kirim();
  }

  Future<void> _muatProfil({String? email, String? sandi}) async {
    setState(() => _memuat = true);
    _akunKiosk = await Sesi.namaAkunKiosk();
    if (_akunKiosk != null) {
      // Mode kiosk: tidak perlu menunggu login/profil
      if (mounted) setState(() => _memuat = false);
      return;
    }
    final p = sb.auth.currentSession == null ? null : await Sesi.muatProfil();
    if (p != null && ['kiosk', 'gl', 'admin'].contains(p.peran)) {
      if (email != null && sandi != null) {
        await Sesi.aturModeKiosk(email, sandi, p.nama);
        _akunKiosk = p.nama;
        // Daftarkan HP ini sebagai kiosk otomatis (tidak perlu langkah terpisah)
        try {
          await DataKiosk.i.daftarkanKiosk('Kiosk Nursery (${p.nama})');
        } catch (_) {}
      } else {
        // Pembaruan dari versi lama: sandi belum tersimpan → login sekali lagi
        await Sesi.keluar();
        if (mounted) setState(() { _profil = null; _memuat = false; });
        return;
      }
    }
    if (!mounted) return;
    setState(() { _profil = p; _memuat = false; });
    if (p != null) Antrean.i.kirim();
  }

  Future<void> _keluarKiosk() async {
    await Sesi.keluarKiosk();
    _muatProfil();
  }

  Future<void> _keluar() async {
    if (Antrean.i.jumlahMenunggu > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Masih ada absen belum terkirim'),
          content: const Text('Kalau keluar sekarang, absen yang belum terkirim tetap tersimpan, tapi baru terkirim setelah akun yang sama login lagi.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Tetap keluar')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await Sesi.keluar();
    _muatProfil();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _koneksi?.cancel();
    _berkala?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_memuat) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_akunKiosk != null) return LayarKiosk(namaAkun: _akunKiosk!, onKeluar: _keluarKiosk);
    if (sb.auth.currentSession == null) {
      return LayarLogin(onMasuk: (e, s) => _muatProfil(email: e, sandi: s));
    }
    final p = _profil;
    if (p == null) {
      return _pesan('Akun ini belum diberi peran oleh admin, atau belum pernah tersambung internet.');
    }
    switch (p.peran) {
      case 'karyawan':
        return Beranda(profil: p, onKeluar: _keluar);
      default:
        return _pesan('Akun ini belum punya peran di aplikasi absen.');
    }
  }

  Widget _pesan(String teks) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(teks, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _muatProfil, child: const Text('Coba lagi')),
              TextButton(onPressed: _keluar, child: const Text('Keluar')),
            ]),
          ),
        ),
      );
}
