import 'dart:math';

import 'package:android_id/android_id.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

SupabaseClient get sb => Supabase.instance.client;

/// Identitas HP kiosk — pengganti login.
/// ID HP + kunci rahasia acak yang dibuat sekali dan disimpan terenkripsi
/// (Android Keystore). Server hanya menyimpan hash kuncinya, dan HP baru
/// bisa dipakai setelah disetujui admin/GL di website.
class Sesi {
  static const _aman = FlutterSecureStorage();
  static String? _deviceId;
  static String? _rahasia;

  static Future<String> deviceId() async {
    _deviceId ??= await const AndroidId().getId() ?? 'tanpa-id';
    return _deviceId!;
  }

  static Future<String> rahasia() async {
    if (_rahasia != null) return _rahasia!;
    var r = await _aman.read(key: 'kiosk_rahasia');
    if (r == null) {
      final acak = Random.secure();
      r = List.generate(32, (_) => acak.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
      await _aman.write(key: 'kiosk_rahasia', value: r);
    }
    _rahasia = r;
    return r;
  }

  /// Parameter identitas untuk semua fungsi kiosk di server.
  static Future<Map<String, dynamic>> identitas() async =>
      {'p_device': await deviceId(), 'p_rahasia': await rahasia()};
}
