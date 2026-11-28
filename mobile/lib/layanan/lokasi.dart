import 'package:geolocator/geolocator.dart';

class Posisi {
  final double lat;
  final double lon;
  final double akurasi;
  final DateTime waktuGps; // waktu dari satelit GPS (UTC), bukan jam HP
  final bool mock;
  Posisi(this.lat, this.lon, this.akurasi, this.waktuGps, this.mock);
}

class GagalLokasi implements Exception {
  final String pesan;
  GagalLokasi(this.pesan);
  @override
  String toString() => pesan;
}

class Lokasi {
  /// Ambil posisi langsung dari chip GPS (LocationManager), bukan lokasi
  /// jaringan, supaya waktunya berasal dari satelit dan bisa dicek fake GPS.
  static Future<Posisi> ambil({int akurasiTarget = 25}) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw GagalLokasi('GPS mati. Nyalakan lokasi (GPS) di HP.');
    }
    var izin = await Geolocator.checkPermission();
    if (izin == LocationPermission.denied) izin = await Geolocator.requestPermission();
    if (izin == LocationPermission.denied || izin == LocationPermission.deniedForever) {
      throw GagalLokasi('Izin lokasi ditolak. Buka Pengaturan → Aplikasi → Absen → Izin → Lokasi.');
    }

    final setelan = AndroidSettings(
      accuracy: LocationAccuracy.best,
      forceLocationManager: true,
      distanceFilter: 0,
    );

    // Tunggu sampai akurasi cukup bagus (maks ~45 detik), ambil yang terbaik
    Position? terbaik;
    try {
      await for (final p in Geolocator.getPositionStream(locationSettings: setelan)
          .timeout(const Duration(seconds: 45))) {
        if (terbaik == null || p.accuracy < terbaik.accuracy) terbaik = p;
        if (p.isMocked) break; // langsung laporkan, server yang menolak
        if (p.accuracy <= akurasiTarget) break;
      }
    } catch (_) {
      // timeout: pakai posisi terbaik yang sempat didapat
    }
    if (terbaik == null) {
      throw GagalLokasi('Sinyal GPS belum didapat. Pindah ke tempat terbuka lalu coba lagi.');
    }
    return Posisi(terbaik.latitude, terbaik.longitude, terbaik.accuracy,
        terbaik.timestamp.toUtc(), terbaik.isMocked);
  }
}
