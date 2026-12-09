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
  int percobaan; // berapa kali gagal dikirim (tetap dicoba terus)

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
    this.percobaan = 0,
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
        'percobaan': percobaan,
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
        percobaan: j['percobaan'] ?? 0,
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

/// Antrean absen offline. Semua absen disimpan di HP dulu (memori + file foto),
/// lalu dikirim begitu ada internet. Absen yang belum terkirim TIDAK PERNAH dihapus:
/// tetap disimpan & dicoba ulang sampai sampai di server (client_id → kirim ulang aman).
class Antrean extends ChangeNotifier {
  Antrean._();
  static final Antrean i = Antrean._();

  static const _kunci = 'antrean_absen';
  final List<ItemAbsen> _item = [];
  bool _sedangKirim = false;
  DateTime? _mulaiKirim;
  DateTime? terakhirBerhasil; // terakhir kali server membalas
  bool get sedangKirim => _sedangKirim;

  List<ItemAbsen> get semua => List.unmodifiable(_item.reversed);
  int get jumlahMenunggu => _item.where((e) => e.status == 'menunggu').length;
  List<ItemAbsen> get belumTerkirim => _item.where((e) => e.status == 'menunggu').toList().reversed.toList();

  Future<void> muat() async {
    final sp = await SharedPreferences.getInstance();
    final s = sp.getString(_kunci);
    _item
      ..clear()
      ..addAll(s == null
          ? []
          : (jsonDecode(s) as List).map((e) => ItemAbsen.fromJson(Map<String, dynamic>.from(e))));
    // Versi lama menandai sebagian absen "gagal" dan berhenti mengirim → kirim ulang
    for (final e in _item.where((e) => e.status == 'gagal')) {
      e.status = 'menunggu';
    }
    // Riwayat yang SUDAH terkirim disimpan 60 hari; yang belum terkirim tidak pernah dihapus
    final batas = DateTime.now().toUtc().subtract(const Duration(days: 60));
    _item.removeWhere((e) => e.status == 'terkirim' && e.waktuGps.isBefore(batas));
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
    // Pengaman: pengiriman yang macet > 2 menit dianggap selesai supaya bisa dicoba lagi
    if (_sedangKirim && _mulaiKirim != null && DateTime.now().difference(_mulaiKirim!).inMinutes >= 2) {
      _sedangKirim = false;
    }
    if (_sedangKirim || jumlahMenunggu == 0) return 0;
    _sedangKirim = true;
    _mulaiKirim = DateTime.now();
    notifyListeners();
    var berhasil = 0;
    try {
      final id = await Sesi.identitas();
      for (final it in _item.where((e) => e.status == 'menunggu').toList()) {
        try {
          // 1. Unggah selfie
          if (it.fotoPath == null) {
            final f = File(it.fotoLokal);
            final path = 'kiosk/${id['p_device']}/${it.tanggalWib}/${it.clientId}.jpg';
            if (await f.exists()) {
              try {
                await sb.storage.from(bucketFoto).upload(path, f,
                    fileOptions: const FileOptions(contentType: 'image/jpeg')).timeout(const Duration(seconds: 40));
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
          it.pesan = null;
          terakhirBerhasil = DateTime.now();
          it.diterima = m['diterima'] == true;
          it.alasan = List<String>.from(m['alasan'] ?? const []);
          berhasil++;
          await _simpan();
          notifyListeners();
        } on PostgrestException catch (e) {
          // HP belum/tidak lagi disetujui → simpan dulu, kirim setelah disetujui
          if (e.message.contains('KIOSK_BELUM_DISETUJUI')) break;
          // Galat server lain: tetap disimpan & dicoba lagi nanti, lanjut ke absen berikutnya
          it.percobaan++;
          it.pesan = e.message;
          await _simpan();
          notifyListeners();
        } on StorageException catch (e) {
          if (e.statusCode == '400') {
            // Foto ditolak (mis. rusak) → kirim data absennya saja tanpa foto
            it.fotoPath = '';
            it.pesan = 'Foto tidak bisa diunggah: ${e.message}';
            await _simpan();
            notifyListeners();
          } else {
            it.percobaan++;
            break; // kemungkinan jaringan, coba lagi nanti
          }
        } catch (_) {
          it.percobaan++;
          await _simpan();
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
