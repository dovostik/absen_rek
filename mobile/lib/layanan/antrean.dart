import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';
import 'sesi.dart';

/// Satu absen yang tersimpan di HP. Status: menunggu → terkirim | gagal
class ItemAbsen {
  final String clientId;
  final String karyawanId;
  final String karyawanNama;
  final String jenis; // masuk | pulang
  final Map<String, dynamic> payload;
  final String fotoLokal;
  String? fotoPath; // path di storage setelah terunggah
  String status;
  bool? diterima;
  List<String> alasan;
  String? pesan;

  ItemAbsen({
    required this.clientId,
    required this.karyawanId,
    required this.karyawanNama,
    required this.jenis,
    required this.payload,
    required this.fotoLokal,
    this.fotoPath,
    this.status = 'menunggu',
    this.diterima,
    this.alasan = const [],
    this.pesan,
  });

  DateTime get waktuGps => DateTime.parse(payload['waktu_gps']);
  String get tanggalWib => waktuGps.toUtc().add(offsetWib).toIso8601String().substring(0, 10);

  Map<String, dynamic> toJson() => {
        'clientId': clientId,
        'karyawanId': karyawanId,
        'karyawanNama': karyawanNama,
        'jenis': jenis,
        'payload': payload,
        'fotoLokal': fotoLokal,
        'fotoPath': fotoPath,
        'status': status,
        'diterima': diterima,
        'alasan': alasan,
        'pesan': pesan,
      };

  factory ItemAbsen.fromJson(Map<String, dynamic> j) => ItemAbsen(
        clientId: j['clientId'],
        karyawanId: j['karyawanId'],
        karyawanNama: j['karyawanNama'] ?? '',
        jenis: j['jenis'],
        payload: Map<String, dynamic>.from(j['payload']),
        fotoLokal: j['fotoLokal'],
        fotoPath: j['fotoPath'],
        status: j['status'],
        diterima: j['diterima'],
        alasan: List<String>.from(j['alasan'] ?? const []),
        pesan: j['pesan'],
      );
}

const _teksAlasan = {
  'fake_gps': 'Terdeteksi fake GPS',
  'di_luar_area_kerja': 'Di luar area kerja',
  'akurasi_gps_buruk': 'GPS kurang akurat',
  'liveness_gagal': 'Cek wajah gagal',
  'wajah_tidak_cocok': 'Wajah tidak cocok',
  'wajah_belum_diregistrasi': 'Wajah belum diregistrasi',
  'wajah_belum_diverifikasi': 'Wajah menunggu verifikasi GL',
  'hp_bukan_milik_karyawan': 'HP ini bukan milik karyawan tsb',
  'hp_belum_didaftarkan': 'HP belum didaftarkan',
  'hp_belum_diverifikasi': 'HP belum diverifikasi GL',
  'kiosk_tidak_terdaftar': 'HP kiosk belum didaftarkan admin',
  'waktu_tidak_wajar': 'Waktu tidak wajar',
};
String teksAlasan(String a) => _teksAlasan[a] ?? a;

/// Antrean absen offline. Semua absen masuk antrean dulu, lalu dikirim
/// begitu ada internet. Server memakai client_id sehingga kirim ulang aman.
class Antrean extends ChangeNotifier {
  Antrean._();
  static final Antrean i = Antrean._();

  static const _kunci = 'antrean_absen';
  final List<ItemAbsen> _item = [];
  bool _sedangKirim = false;
  bool get sedangKirim => _sedangKirim;

  List<ItemAbsen> get semua => List.unmodifiable(_item.reversed);
  int get jumlahMenunggu => _item.where((e) => e.status == 'menunggu').length;

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kunci);
    _item
      ..clear()
      ..addAll(s == null
          ? []
          : (jsonDecode(s) as List).map((e) => ItemAbsen.fromJson(Map<String, dynamic>.from(e))));
    // Simpan riwayat 60 hari terakhir saja
    final batas = DateTime.now().toUtc().subtract(const Duration(days: 60));
    _item.removeWhere((e) => e.status != 'menunggu' && e.waktuGps.isBefore(batas));
    notifyListeners();
  }

  Future<void> _simpan() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_kunci, jsonEncode(_item.map((e) => e.toJson()).toList()));
  }

  Future<void> tambah(ItemAbsen item) async {
    _item.add(item);
    await _simpan();
    notifyListeners();
  }

  /// Kirim semua yang menunggu. Mengembalikan jumlah yang berhasil terkirim.
  Future<int> kirim() async {
    if (_sedangKirim || jumlahMenunggu == 0) return 0;
    _sedangKirim = true;
    notifyListeners();
    var berhasil = 0;
    final id = await Sesi.identitas();
    try {
      for (final it in _item.where((e) => e.status == 'menunggu').toList()) {
        try {
          // 1. Unggah selfie
          if (it.fotoPath == null) {
            final f = File(it.fotoLokal);
            final path = 'kiosk/${id['p_device']}/${it.tanggalWib}/${it.clientId}.jpg';
            if (await f.exists()) {
              try {
                await sb.storage.from(bucketFoto).upload(path, f,
                    fileOptions: const FileOptions(contentType: 'image/jpeg'));
              } on StorageException catch (e) {
                // Sudah terunggah pada percobaan sebelumnya → anggap beres
                if (e.statusCode != '409' && !e.message.toLowerCase().contains('exist')) rethrow;
              }
              it.fotoPath = path;
            } else {
              it.fotoPath = '';
            }
            await _simpan();
          }
          // 2. Kirim data absen (server memeriksa semuanya)
          final hasil = await sb.rpc('absen_kiosk_kirim', params: {
            ...id,
            'p': {...it.payload, 'foto_path': it.fotoPath},
          }).timeout(const Duration(seconds: 20));
          final m = Map<String, dynamic>.from(hasil as Map);
          it.status = 'terkirim';
          it.diterima = m['diterima'] == true;
          it.alasan = List<String>.from(m['alasan'] ?? const []);
          berhasil++;
          await _simpan();
          notifyListeners();
        } on PostgrestException catch (e) {
          // HP belum/tidak lagi disetujui → simpan dulu, kirim setelah disetujui
          if (e.message.contains('KIOSK_BELUM_DISETUJUI')) break;
          // Ditolak server karena data (bukan karena jaringan) → jangan diulang terus
          it.status = 'gagal';
          it.pesan = e.message;
          await _simpan();
          notifyListeners();
        } on StorageException catch (e) {
          if (e.statusCode == '400') {
            it.status = 'gagal';
            it.pesan = 'Foto ditolak server: ${e.message}';
            await _simpan();
            notifyListeners();
          } else {
            break; // kemungkinan jaringan, coba lagi nanti
          }
        } catch (_) {
          break; // offline / timeout: berhenti, coba lagi nanti
        }
      }
    } finally {
      _sedangKirim = false;
      notifyListeners();
    }
    return berhasil;
  }
}
