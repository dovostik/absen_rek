import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'sesi.dart';

class KaryawanKiosk {
  final String id;
  final String nama;
  final String jabatan;
  final String kategori;
  final List<List<double>> template;
  final String? fotoPath; // path di storage
  String? fotoLokal; // foto daftar yang diambil di HP ini (ditampilkan saat absen)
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

  static List<List<double>> _vektor(dynamic v) => (v as List? ?? [])
      .map((x) => (x as List).map((y) => (y as num).toDouble()).toList())
      .toList();

  factory KaryawanKiosk.fromJson(Map<String, dynamic> j) => KaryawanKiosk(
        id: j['id'],
        nama: j['nama'],
        jabatan: j['jabatan'] ?? '',
        kategori: j['kategori'] ?? '',
        template: _vektor(j['template']),
        fotoPath: j['fotoPath'],
        fotoLokal: j['fotoLokal'],
        terverifikasi: j['terverifikasi'] ?? true,
      );
}

/// Data kiosk, disimpan di HP supaya tetap jalan offline.
/// Status HP: 'baru' (belum minta), 'menunggu' (menunggu disetujui di
/// website), 'aktif', 'perlu_reset' (dipasang ulang; admin harus hapus HP
/// lama di website).
class DataKiosk {
  DataKiosk._();
  static final DataKiosk i = DataKiosk._();

  static const _kunci = 'kiosk_data_v3';
  List<KaryawanKiosk> karyawan = [];
  double minSkor = 0.55;
  double selisihMin = 0.08;
  String jamMasuk = '07:00';
  String jamPulang = '16:00';
  int toleransiMenit = 0;
  String status = 'baru';
  String namaKiosk = '';
  bool? tersambung;

  /// Menit pulang lebih awal dari jam pulang (0 = tidak).
  int hitungPulangCepat(DateTime waktuUtc) {
    final wib = waktuUtc.toUtc().add(offsetWib);
    final b = jamPulang.split(':');
    final pulang = DateTime.utc(wib.year, wib.month, wib.day, int.parse(b[0]), int.parse(b.length > 1 ? b[1] : '0'));
    final selisih = pulang.difference(wib).inMinutes;
    return selisih > 0 ? selisih : 0;
  }

  Map<String, List<List<double>>> get template =>
      {for (final k in karyawan.where((k) => k.terdaftar)) k.id: k.template};

  KaryawanKiosk? cari(String id) => karyawan.where((k) => k.id == id).firstOrNull;

  /// Menit terlambat (0 = tepat waktu) untuk waktu absen masuk (UTC).
  int hitungTelat(DateTime waktuUtc) {
    final wib = waktuUtc.toUtc().add(offsetWib);
    final bagian = jamMasuk.split(':');
    final masuk = DateTime.utc(wib.year, wib.month, wib.day, int.parse(bagian[0]),
        int.parse(bagian.length > 1 ? bagian[1] : '0'));
    final selisih = wib.difference(masuk).inMinutes;
    return selisih > toleransiMenit ? selisih : 0;
  }

  Future<void> muatLokal() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kunci);
    if (s == null) return;
    final j = jsonDecode(s);
    karyawan = (j['karyawan'] as List).map((e) => KaryawanKiosk.fromJson(Map<String, dynamic>.from(e))).toList();
    minSkor = (j['minSkor'] as num?)?.toDouble() ?? minSkor;
    selisihMin = (j['selisihMin'] as num?)?.toDouble() ?? selisihMin;
    jamMasuk = j['jamMasuk'] ?? jamMasuk;
    jamPulang = j['jamPulang'] ?? jamPulang;
    toleransiMenit = j['toleransiMenit'] ?? toleransiMenit;
    status = j['status'] ?? status;
    namaKiosk = j['namaKiosk'] ?? namaKiosk;
  }

  Future<void> _simpan() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunci, jsonEncode({
      'karyawan': karyawan.map((k) => k.toJson()).toList(),
      'minSkor': minSkor,
      'selisihMin': selisihMin,
      'jamMasuk': jamMasuk,
      'jamPulang': jamPulang,
      'toleransiMenit': toleransiMenit,
      'status': status,
      'namaKiosk': namaKiosk,
    }));
  }

  /// Minta HP ini dijadikan kiosk (idempoten). Mengembalikan status.
  Future<String> minta() async {
    final info = 'Android ${Platform.operatingSystemVersion}';
    final hasil = await sb.rpc('absen_kiosk_minta', params: {
      'p_device': await Sesi.deviceId(),
      'p_rahasia': await Sesi.rahasia(),
      'p_info': info.length > 190 ? info.substring(0, 190) : info,
    }).timeout(const Duration(seconds: 15));
    status = hasil as String;
    await _simpan();
    return status;
  }

  /// Ambil data terbaru dari server. Gagal (offline) → tetap pakai data lokal.
  Future<bool> segarkan() async {
    try {
      final j = Map<String, dynamic>.from(await sb
          .rpc('absen_kiosk_data', params: await Sesi.identitas())
          .timeout(const Duration(seconds: 20)) as Map);
      tersambung = true;
      final st = j['status'] as String;
      if (st == 'tidak_dikenal') {
        status = await minta();
        return false;
      }
      status = st;
      namaKiosk = j['nama'] ?? namaKiosk;
      if (st != 'aktif') {
        await _simpan();
        return false;
      }
      final lama = {for (final k in karyawan) k.id: k};
      karyawan = (j['karyawan'] as List).map((e) {
        final r = Map<String, dynamic>.from(e);
        final t = r['wajah_template'];
        final sebelum = lama[r['id']];
        return KaryawanKiosk(
          id: r['id'],
          nama: r['nama'],
          jabatan: r['jabatan'] ?? '',
          kategori: r['kategori'] ?? '',
          template: t == null ? [] : KaryawanKiosk._vektor(t['vektor']),
          fotoPath: r['wajah_foto_path'],
          // foto lokal hanya dipakai kalau masih foto yang sama
          fotoLokal: sebelum?.fotoPath == r['wajah_foto_path'] ? sebelum?.fotoLokal : null,
          terverifikasi: r['wajah_terverifikasi'] ?? true,
        );
      }).toList();
      final aw = j['ambang_wajah'];
      if (aw is Map) {
        minSkor = (aw['min_skor'] as num?)?.toDouble() ?? minSkor;
        selisihMin = (aw['selisih_min'] as num?)?.toDouble() ?? selisihMin;
      }
      final jk = j['jam_kerja'];
      if (jk is Map) {
        jamMasuk = jk['masuk'] ?? jamMasuk;
        jamPulang = jk['pulang'] ?? jamPulang;
        toleransiMenit = (jk['toleransi_menit'] as num?)?.toInt() ?? toleransiMenit;
      }
      await _simpan();
      return true;
    } catch (_) {
      tersambung = false;
      return false;
    }
  }

  Future<void> setelahRegistrasi(String id, List<List<double>> vektor, String fotoPath, String fotoLokal) async {
    final k = cari(id);
    if (k == null) return;
    karyawan[karyawan.indexOf(k)] = KaryawanKiosk(
      id: k.id, nama: k.nama, jabatan: k.jabatan, kategori: k.kategori,
      template: vektor, fotoPath: fotoPath, fotoLokal: fotoLokal, terverifikasi: false,
    );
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
