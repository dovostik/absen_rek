import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../config.dart';
import 'sesi.dart';

class KaryawanKiosk {
  final String id;
  final String nama;
  final String jabatan;
  final String kategori;
  final List<List<double>> template;
  final String? fotoPath; // path di storage
  String? fotoLokal; // salinan di HP untuk ditampilkan offline
  final bool terverifikasi;

  KaryawanKiosk({
    required this.id,
    required this.nama,
    required this.jabatan,
    required this.kategori,
    required this.template,
    this.fotoPath,
    this.fotoLokal,
    this.terverifikasi = true,
  });

  bool get terdaftar => template.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'id': id, 'nama': nama, 'jabatan': jabatan, 'kategori': kategori,
        'template': template, 'fotoPath': fotoPath, 'fotoLokal': fotoLokal, 'terverifikasi': terverifikasi,
      };

  factory KaryawanKiosk.fromJson(Map<String, dynamic> j) => KaryawanKiosk(
        id: j['id'],
        nama: j['nama'],
        jabatan: j['jabatan'] ?? '',
        kategori: j['kategori'] ?? '',
        template: (j['template'] as List? ?? [])
            .map((v) => (v as List).map((x) => (x as num).toDouble()).toList())
            .toList(),
        fotoPath: j['fotoPath'],
        fotoLokal: j['fotoLokal'],
        terverifikasi: j['terverifikasi'] ?? true,
      );
}

/// Data yang dibutuhkan kiosk, disimpan di HP supaya tetap jalan offline.
class DataKiosk {
  DataKiosk._();
  static final DataKiosk i = DataKiosk._();

  static const _kunci = 'kiosk_data_v2';
  List<KaryawanKiosk> karyawan = [];
  double minSkor = 0.55;
  double selisihMin = 0.08;
  bool? kioskTerdaftar;
  bool? tersambung; // terakhir berhasil login/sinkron
  // Hash PIN pengawas; bawaan = PIN 2580 (ganti di web → Pengaturan)
  String pinHash = sha256.convert(utf8.encode('absen-rek:2580')).toString();

  String jamMasuk = '07:00';
  int toleransiMenit = 0;

  /// Menit terlambat (0 = tepat waktu) untuk waktu absen masuk (UTC).
  int hitungTelat(DateTime waktuUtc) {
    final wib = waktuUtc.toUtc().add(offsetWib);
    final bagian = jamMasuk.split(':');
    final masuk = DateTime.utc(wib.year, wib.month, wib.day, int.parse(bagian[0]), int.parse(bagian.length > 1 ? bagian[1] : '0'));
    final selisih = wib.difference(masuk).inMinutes;
    return selisih > toleransiMenit ? selisih : 0;
  }

  bool cekPin(String pin) => sha256.convert(utf8.encode('absen-rek:$pin')).toString() == pinHash;

  Map<String, List<List<double>>> get template =>
      {for (final k in karyawan.where((k) => k.terdaftar)) k.id: k.template};

  KaryawanKiosk? cari(String id) => karyawan.where((k) => k.id == id).firstOrNull;

  Future<void> muatLokal() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kunci);
    if (s == null) return;
    final j = jsonDecode(s);
    karyawan = (j['karyawan'] as List).map((e) => KaryawanKiosk.fromJson(Map<String, dynamic>.from(e))).toList();
    minSkor = (j['minSkor'] as num?)?.toDouble() ?? minSkor;
    selisihMin = (j['selisihMin'] as num?)?.toDouble() ?? selisihMin;
    kioskTerdaftar = j['kioskTerdaftar'];
    pinHash = j['pinHash'] ?? pinHash;
    jamMasuk = j['jamMasuk'] ?? jamMasuk;
    toleransiMenit = j['toleransiMenit'] ?? toleransiMenit;
  }

  Future<void> _simpan() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunci, jsonEncode({
      'karyawan': karyawan.map((k) => k.toJson()).toList(),
      'minSkor': minSkor,
      'selisihMin': selisihMin,
      'kioskTerdaftar': kioskTerdaftar,
      'pinHash': pinHash,
      'jamMasuk': jamMasuk,
      'toleransiMenit': toleransiMenit,
    }));
  }

  /// Ambil data terbaru dari server (butuh internet). Gagal → tetap pakai data lokal.
  Future<bool> segarkan() async {
    if (!await Sesi.pastikanLogin()) {
      tersambung = false;
      return false;
    }
    try {
      List rows;
      try {
        rows = await sb
            .from('absen_karyawan')
            .select('id,nama,jabatan,kategori,wajah_template,wajah_foto_path,wajah_terverifikasi')
            .eq('aktif', true)
            .order('nama')
            .timeout(const Duration(seconds: 15));
      } on PostgrestException {
        // Database belum punya kolom verifikasi (migrasi 8 belum dipasang)
        rows = await sb
            .from('absen_karyawan')
            .select('id,nama,jabatan,kategori,wajah_template,wajah_foto_path')
            .eq('aktif', true)
            .order('nama')
            .timeout(const Duration(seconds: 15));
      }
      final lama = {for (final k in karyawan) k.id: k};
      final dir = await getApplicationDocumentsDirectory();
      final folder = Directory('${dir.path}/foto_daftar')..createSync(recursive: true);
      final baru = <KaryawanKiosk>[];
      for (final r in rows) {
        final t = r['wajah_template'];
        final k = KaryawanKiosk(
          id: r['id'],
          nama: r['nama'],
          jabatan: r['jabatan'] ?? '',
          kategori: r['kategori'] ?? '',
          template: t == null
              ? []
              : (t['vektor'] as List)
                  .map((v) => (v as List).map((x) => (x as num).toDouble()).toList())
                  .toList(),
          fotoPath: r['wajah_foto_path'],
          fotoLokal: lama[r['id']]?.fotoPath == r['wajah_foto_path'] ? lama[r['id']]?.fotoLokal : null,
          terverifikasi: r['wajah_terverifikasi'] ?? true,
        );
        // Unduh foto registrasi untuk ditampilkan saat absen berhasil
        if (k.fotoPath != null && (k.fotoLokal == null || !File(k.fotoLokal!).existsSync())) {
          try {
            final b = await sb.storage.from(bucketFoto).download(k.fotoPath!);
            final f = File('${folder.path}/${k.id}.jpg');
            await f.writeAsBytes(b);
            k.fotoLokal = f.path;
          } catch (_) {}
        }
        baru.add(k);
      }
      karyawan = baru;

      final setel = await sb.from('absen_setting').select('value').eq('key', 'ambang_wajah').maybeSingle();
      if (setel != null) {
        minSkor = (setel['value']['min_skor'] as num?)?.toDouble() ?? minSkor;
        selisihMin = (setel['value']['selisih_min'] as num?)?.toDouble() ?? selisihMin;
      }
      final pin = await sb.from('absen_setting').select('value').eq('key', 'kiosk_pin').maybeSingle();
      if (pin != null && pin['value']['hash'] is String) pinHash = pin['value']['hash'];
      final jk = await sb.from('absen_setting').select('value').eq('key', 'jam_kerja').maybeSingle();
      if (jk != null) {
        jamMasuk = jk['value']['masuk'] ?? jamMasuk;
        toleransiMenit = (jk['value']['toleransi_menit'] as num?)?.toInt() ?? toleransiMenit;
      }
      final dev = await Sesi.deviceId();
      final p = await sb.from('absen_perangkat').select('aktif').eq('device_id', dev).maybeSingle();
      kioskTerdaftar = p != null && p['aktif'] == true;
      tersambung = true;
      await _simpan();
      return true;
    } catch (_) {
      tersambung = false;
      return false;
    }
  }

  Future<void> setelahRegistrasi(String id, List<List<double>> vektor, String fotoPath, String fotoLokal,
      {bool terverifikasi = true}) async {
    final k = cari(id);
    if (k == null) return;
    final idx = karyawan.indexOf(k);
    karyawan[idx] = KaryawanKiosk(
      id: k.id, nama: k.nama, jabatan: k.jabatan, kategori: k.kategori,
      template: vektor, fotoPath: fotoPath, fotoLokal: fotoLokal, terverifikasi: terverifikasi,
    );
    await _simpan();
  }

  Future<void> daftarkanKiosk(String nama) async {
    final dev = await Sesi.deviceId();
    final ada = await sb.from('absen_perangkat').select('device_id').eq('device_id', dev).maybeSingle();
    if (ada == null) await sb.from('absen_perangkat').insert({'device_id': dev, 'nama': nama});
    kioskTerdaftar = true;
    await _simpan();
  }
}

/// GPS kiosk dibiarkan menyala terus supaya absen tidak menunggu GPS.
/// Waktu absen = jam HP dikoreksi selisih dengan jam satelit GPS, sehingga
/// mengubah jam HP tidak berpengaruh.
class GpsKiosk {
  GpsKiosk._();
  static final GpsKiosk i = GpsKiosk._();

  Position? terakhir;
  Duration? _selisihJam; // waktu GPS − jam HP
  StreamSubscription<Position>? _sub;
  String? galat;

  Future<void> mulai() async {
    if (_sub != null) return;
    if (!await Geolocator.isLocationServiceEnabled()) {
      galat = 'GPS mati — nyalakan lokasi HP.';
      return;
    }
    var izin = await Geolocator.checkPermission();
    if (izin == LocationPermission.denied) izin = await Geolocator.requestPermission();
    if (izin == LocationPermission.denied || izin == LocationPermission.deniedForever) {
      galat = 'Izin lokasi ditolak.';
      return;
    }
    galat = null;
    _sub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(accuracy: LocationAccuracy.best, forceLocationManager: true, distanceFilter: 0),
    ).listen((p) {
      terakhir = p;
      _selisihJam = p.timestamp.toUtc().difference(DateTime.now().toUtc());
    });
  }

  bool get siap {
    final p = terakhir;
    return p != null && DateTime.now().toUtc().add(_selisihJam ?? Duration.zero).difference(p.timestamp.toUtc()).inMinutes < 10;
  }

  DateTime get sekarang => DateTime.now().toUtc().add(_selisihJam ?? Duration.zero);

  void berhenti() {
    _sub?.cancel();
    _sub = null;
  }
}
