import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../layanan/antrean.dart';
import '../layanan/sesi.dart';
import 'alur_absen.dart';
import 'widget.dart';

/// Mode kiosk: satu HP di area kerja dipakai bergantian sebagai cadangan
/// kalau HP karyawan mati/rusak. Tetap pakai cek wajah & selfie.
class LayarKiosk extends StatefulWidget {
  final Profil profil;
  final VoidCallback onKeluar;
  const LayarKiosk({super.key, required this.profil, required this.onKeluar});

  @override
  State<LayarKiosk> createState() => _LayarKioskState();
}

class _LayarKioskState extends State<LayarKiosk> {
  static const _kunciDaftar = 'kiosk_karyawan';
  List<Map<String, dynamic>> _karyawan = [];
  String _cari = '';
  String? _deviceId;
  String? _galat;

  @override
  void initState() {
    super.initState();
    Sesi.deviceId().then((d) => setState(() => _deviceId = d));
    _muat();
  }

  Future<void> _muat() async {
    final sp = await SharedPreferences.getInstance();
    try {
      final data = await sb
          .from('absen_karyawan')
          .select('id,nama,kategori')
          .eq('aktif', true)
          .order('nama')
          .timeout(const Duration(seconds: 12));
      _karyawan = List<Map<String, dynamic>>.from(data);
      await sp.setString(_kunciDaftar, jsonEncode(_karyawan));
      _galat = null;
    } catch (_) {
      final s = sp.getString(_kunciDaftar);
      _karyawan = s == null ? [] : List<Map<String, dynamic>>.from(jsonDecode(s));
      _galat = 'Offline — memakai daftar karyawan tersimpan.';
    }
    await Antrean.i.kirim();
    if (mounted) setState(() {});
  }

  Future<void> _pilih(Map<String, dynamic> k) async {
    final jenis = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(k['nama'], style: Theme.of(c).textTheme.titleLarge),
            const SizedBox(height: 12),
            TombolBesar(label: 'MASUK', ikon: Icons.login, warna: Colors.green.shade700, onTap: () => Navigator.pop(c, 'masuk')),
            const SizedBox(height: 10),
            TombolBesar(label: 'PULANG', ikon: Icons.logout, warna: Colors.orange.shade800, onTap: () => Navigator.pop(c, 'pulang')),
          ]),
        ),
      ),
    );
    if (jenis == null || !mounted) return;
    await jalankanAbsen(context, karyawanId: k['id'], karyawanNama: k['nama'], jenis: jenis);
    if (mounted) setState(() => _cari = '');
  }

  @override
  Widget build(BuildContext context) {
    final daftar = _karyawan
        .where((k) => (k['nama'] as String).toLowerCase().contains(_cari.toLowerCase()))
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Kiosk Absen'),
        actions: [
          IconButton(onPressed: _muat, icon: const Icon(Icons.refresh), tooltip: 'Muat ulang'),
          IconButton(onPressed: widget.onKeluar, icon: const Icon(Icons.logout), tooltip: 'Keluar'),
        ],
      ),
      body: Column(children: [
        if (_galat != null) MaterialBanner(content: Text(_galat!), actions: const [SizedBox.shrink()]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Cari nama', border: OutlineInputBorder()),
            onChanged: (v) => setState(() => _cari = v),
          ),
        ),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: StatusAntrean()),
        Expanded(
          child: ListView.separated(
            itemCount: daftar.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) => ListTile(
              leading: CircleAvatar(child: Text((daftar[i]['nama'] as String).substring(0, 1))),
              title: Text(daftar[i]['nama']),
              subtitle: Text(daftar[i]['kategori'] ?? ''),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _pilih(daftar[i]),
            ),
          ),
        ),
        ListTile(
          dense: true,
          title: Text('ID kiosk: ${_deviceId ?? '-'}', style: const TextStyle(fontSize: 12)),
          subtitle: const Text('Daftarkan ID ini di web admin → Pengguna → HP Kiosk', style: TextStyle(fontSize: 11)),
          trailing: IconButton(
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () => Clipboard.setData(ClipboardData(text: _deviceId ?? '')),
          ),
        ),
      ]),
    );
  }
}
