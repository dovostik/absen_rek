import 'dart:convert';

import 'package:android_id/android_id.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get sb => Supabase.instance.client;

/// Profil akun yang login. Disimpan lokal supaya aplikasi tetap bisa
/// dipakai absen saat tidak ada sinyal.
class Profil {
  final String uid;
  final String nama;
  final String peran; // karyawan | kiosk | gl | admin
  final String? karyawanId;
  final String? karyawanNama;
  final String? deviceTerikat;
  final bool deviceTerverifikasi;

  Profil({
    required this.uid,
    required this.nama,
    required this.peran,
    this.karyawanId,
    this.karyawanNama,
    this.deviceTerikat,
    this.deviceTerverifikasi = false,
  });

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'nama': nama,
        'peran': peran,
        'karyawanId': karyawanId,
        'karyawanNama': karyawanNama,
        'deviceTerikat': deviceTerikat,
        'deviceTerverifikasi': deviceTerverifikasi,
      };

  factory Profil.fromJson(Map<String, dynamic> j) => Profil(
        uid: j['uid'],
        nama: j['nama'] ?? '',
        peran: j['peran'],
        karyawanId: j['karyawanId'],
        karyawanNama: j['karyawanNama'],
        deviceTerikat: j['deviceTerikat'],
        deviceTerverifikasi: j['deviceTerverifikasi'] ?? false,
      );
}

class Sesi {
  static const _kunciProfil = 'profil';
  static String? _deviceId;

  /// ID perangkat Android (tetap selama aplikasi tidak di-reset pabrik /
  /// ditandatangani ulang dengan kunci lain).
  static Future<String> deviceId() async {
    _deviceId ??= await const AndroidId().getId() ?? 'tanpa-id';
    return _deviceId!;
  }

  static Future<Profil?> profilLokal() async {
    final p = await SharedPreferences.getInstance();
    final s = p.getString(_kunciProfil);
    if (s == null) return null;
    final prof = Profil.fromJson(jsonDecode(s));
    if (sb.auth.currentUser?.id != prof.uid) return null;
    return prof;
  }

  /// Ambil profil terbaru dari server; jatuh ke salinan lokal kalau offline.
  static Future<Profil?> muatProfil() async {
    final user = sb.auth.currentUser;
    if (user == null) return null;
    try {
      final p = await sb
          .from('absen_pengguna')
          .select('nama,peran,karyawan_id')
          .eq('user_id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 12));
      if (p == null) return null;
      Map<String, dynamic>? k;
      if (p['karyawan_id'] != null) {
        k = await sb
            .from('absen_karyawan')
            .select('nama,device_id,device_terverifikasi')
            .eq('id', p['karyawan_id'])
            .maybeSingle();
      }
      final prof = Profil(
        uid: user.id,
        nama: p['nama'] ?? user.email ?? '',
        peran: p['peran'],
        karyawanId: p['karyawan_id'],
        karyawanNama: k?['nama'],
        deviceTerikat: k?['device_id'],
        deviceTerverifikasi: k?['device_terverifikasi'] ?? false,
      );
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_kunciProfil, jsonEncode(prof.toJson()));
      return prof;
    } catch (_) {
      return profilLokal();
    }
  }

  static Future<void> keluar() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kunciProfil);
    await sb.auth.signOut();
  }

  // ---------------- mode kiosk ----------------
  static const _aman = FlutterSecureStorage();
  static const _kunciMode = 'mode_kiosk';
  static const _kunciNamaAkun = 'kiosk_nama_akun';

  /// Simpan akun kiosk (terenkripsi Android Keystore) supaya aplikasi bisa
  /// login ulang sendiri tanpa pengawas.
  static Future<void> aturModeKiosk(String email, String sandi, String namaAkun) async {
    await _aman.write(key: 'kiosk_email', value: email);
    await _aman.write(key: 'kiosk_sandi', value: sandi);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool(_kunciMode, true);
    await sp.setString(_kunciNamaAkun, namaAkun);
  }

  static Future<String?> namaAkunKiosk() async {
    final sp = await SharedPreferences.getInstance();
    return (sp.getBool(_kunciMode) ?? false) ? (sp.getString(_kunciNamaAkun) ?? 'Kiosk') : null;
  }

  static Future<void> keluarKiosk() async {
    await _aman.deleteAll();
    final sp = await SharedPreferences.getInstance();
    await sp.remove(_kunciMode);
    await sp.remove(_kunciNamaAkun);
    await keluar();
  }

  /// Pastikan ada sesi login yang masih berlaku: perpanjang sesi, atau
  /// login ulang memakai akun kiosk tersimpan. false = offline/akun salah.
  static Future<bool> pastikanLogin() async {
    final s = sb.auth.currentSession;
    if (s != null && !s.isExpired) return true;
    if (s != null) {
      try {
        await sb.auth.refreshSession().timeout(const Duration(seconds: 12));
        return true;
      } catch (_) {}
    }
    final email = await _aman.read(key: 'kiosk_email');
    final sandi = await _aman.read(key: 'kiosk_sandi');
    if (email == null || sandi == null) return false;
    try {
      await sb.auth.signInWithPassword(email: email, password: sandi).timeout(const Duration(seconds: 15));
      return true;
    } catch (_) {
      return false;
    }
  }
}
