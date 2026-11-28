import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:material_ui/material_ui.dart';

/// Syarat posisi kepala sebelum foto diambil.
enum Pose { lurus, kiri, kanan }

/// Kamera depan yang memantau wajah dan mengambil foto otomatis ketika:
/// tepat satu wajah, cukup dekat, posisi kepala sesuai, dan (opsional)
/// lolos cek wajah asli.
///
/// Dua mode:
/// - **Stream** (cepat): frame video dianalisis langsung; cek asli = kedip.
/// - **Foto** (cadangan, semua HP): kalau frame video tidak bisa dibaca
///   pendeteksi dalam 3 detik, kamera memotret beruntun dan setiap JPEG
///   dianalisis; cek asli = toleh sedikit lalu kembali lurus.
class PemindaiWajah extends StatefulWidget {
  final bool aktif;
  /// Teks yang tampil saat pemindai dijeda (default: Memproses…)
  final String? teksJeda;
  final bool wajibKedip; // = wajib cek wajah asli
  final Pose pose;
  final void Function(String pathFoto) onFoto;

  const PemindaiWajah({
    super.key,
    required this.aktif,
    this.teksJeda,
    required this.onFoto,
    this.wajibKedip = true,
    this.pose = Pose.lurus,
  });

  @override
  State<PemindaiWajah> createState() => _PemindaiWajahState();
}

class _PemindaiWajahState extends State<PemindaiWajah> {
  CameraController? _kam;
  CameraDescription? _desc;
  final _detStream = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.2),
  );
  final _detFoto = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.15),
  );

  bool _modeFoto = false;
  bool _sibuk = false;
  bool _mengambil = false;
  bool _loopFotoJalan = false;
  int _fazaKedip = 0; // 0 belum lihat mata terbuka, 1 terbuka, 2 tertutup, 3 kedip selesai
  bool _sudahToleh = false; // cek asli di mode foto
  int _frameOk = 0;
  int _frameTerbaca = 0;
  String? _galatTerakhir;
  Timer? _cekStream;
  String _petunjuk = 'Menyalakan kamera…';
  String? _galat;

  @override
  void initState() {
    super.initState();
    _mulai();
  }

  @override
  void didUpdateWidget(PemindaiWajah old) {
    super.didUpdateWidget(old);
    if (widget.pose != old.pose) _reset();
    if (widget.aktif && !old.aktif) _lanjut();
  }

  Future<void> _mulai() async {
    try {
      final kamera = await availableCameras();
      _desc = kamera.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => kamera.first);
      final k = CameraController(_desc!, ResolutionPreset.high, enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await k.initialize();
      try {
        await k.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {}
      if (!mounted) return;
      setState(() => _kam = k);
      if (widget.aktif) await _jalankan();
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _galat = e.code.contains('AccessDenied') || e.code.contains('Permission')
          ? 'Izin kamera belum diberikan.'
          : 'Kamera tidak bisa dibuka: ${e.description ?? e.code}');
    } catch (e) {
      if (mounted) setState(() => _galat = 'Kamera tidak bisa dibuka: $e');
    }
  }

  Future<void> _cobaLagi() async {
    await _kam?.dispose();
    setState(() { _kam = null; _galat = null; _modeFoto = false; });
    await _mulai();
  }

  Future<void> _jalankan() async {
    _reset();
    _mengambil = false;
    if (_modeFoto) {
      _loopFoto();
      return;
    }
    final k = _kam!;
    try {
      _frameTerbaca = 0;
      await k.startImageStream(_olahStream);
      // Kalau dalam 3 detik tidak ada frame yang terbaca → pindah ke mode foto
      _cekStream?.cancel();
      _cekStream = Timer(const Duration(seconds: 3), () async {
        if (!mounted || _frameTerbaca > 0 || _mengambil) return;
        await _keModeFoto();
      });
    } catch (e) {
      _galatTerakhir = '$e';
      await _keModeFoto();
    }
  }

  Future<void> _keModeFoto() async {
    _cekStream?.cancel();
    final k = _kam;
    if (k != null && k.value.isStreamingImages) {
      try {
        await k.stopImageStream();
      } catch (_) {}
    }
    _modeFoto = true;
    _reset();
    _set('Hadapkan wajah ke kamera');
    _loopFoto();
  }

  Future<void> _lanjut() async {
    if (_kam == null) return;
    await _jalankan();
  }

  void _reset() {
    _fazaKedip = 0;
    _sudahToleh = false;
    _frameOk = 0;
  }

  void _set(String p) {
    if (_petunjuk == p) return;
    _petunjuk = p;
    if (mounted) setState(() {});
  }

  bool _poseCocok(double y) => switch (widget.pose) {
        Pose.lurus => y.abs() < 12,
        Pose.kiri => y > 12 && y < 40,
        Pose.kanan => y < -12 && y > -40,
      };

  String get _teksPose => switch (widget.pose) {
        Pose.lurus => 'Hadap lurus ke kamera',
        Pose.kiri => 'Toleh sedikit ke satu sisi',
        Pose.kanan => 'Toleh sedikit ke sisi sebaliknya',
      };

  /// Menilai satu deteksi. Mengembalikan true kalau foto boleh diambil.
  bool _nilai(List<Face> daftar, double lebarGambar, {required bool modeFoto}) {
    if (daftar.isEmpty) {
      _frameOk = 0;
      _set('Hadapkan wajah ke kamera');
      return false;
    }
    if (daftar.length > 1) {
      _reset();
      _set('Satu orang saja di depan kamera');
      return false;
    }
    final w = daftar.first;
    if (w.boundingBox.width < lebarGambar * 0.25) {
      _frameOk = 0;
      _set('Mendekat ke kamera');
      return false;
    }
    final y = w.headEulerAngleY ?? 0;
    final ki = w.leftEyeOpenProbability ?? 1, ka = w.rightEyeOpenProbability ?? 1;
    final terbuka = ki > 0.5 && ka > 0.5;
    final tertutup = ki < 0.25 && ka < 0.25;

    if (widget.wajibKedip) {
      if (modeFoto) {
        // Foto beruntun jarang menangkap kedipan → cek asli dengan toleh lalu lurus
        if (y.abs() > 18) _sudahToleh = true;
        if (!_sudahToleh) {
          _set('Tolehkan kepala sedikit, lalu kembali lurus');
          return false;
        }
      } else if (_fazaKedip < 3) {
        if (_fazaKedip == 0 && terbuka) _fazaKedip = 1;
        if (_fazaKedip == 1 && tertutup) _fazaKedip = 2;
        if (_fazaKedip == 2 && terbuka) _fazaKedip = 3;
        _set(_fazaKedip == 0 ? 'Buka mata, lihat kamera' : 'Kedipkan mata');
        return false;
      }
    }
    if (!_poseCocok(y)) {
      _frameOk = 0;
      _set(_teksPose);
      return false;
    }
    if (!terbuka) {
      _set('Buka mata');
      return false;
    }
    _frameOk++;
    _set('Tahan…');
    return modeFoto ? true : _frameOk >= 2;
  }

  // ---------------- mode stream ----------------
  /// Frame kamera → NV21 rapat (tanpa padding baris) untuk ML Kit.
  InputImage? _keInput(CameraImage img) {
    final rot = InputImageRotationValue.fromRawValue(_desc!.sensorOrientation) ?? InputImageRotation.rotation270deg;
    final w = img.width, h = img.height;
    final out = Uint8List(w * h * 3 ~/ 2);
    if (img.planes.length == 1) {
      final p = img.planes.first;
      final stride = p.bytesPerRow;
      if (stride == w && p.bytes.length >= out.length) {
        out.setRange(0, out.length, p.bytes);
      } else {
        // Salin baris Y lalu baris VU dengan mengabaikan padding
        for (var r = 0; r < h + h ~/ 2; r++) {
          final src = r * stride;
          if (src + w > p.bytes.length) return null;
          out.setRange(r * w, r * w + w, p.bytes, src);
        }
      }
    } else if (img.planes.length == 3) {
      final yp = img.planes[0], u = img.planes[1], v = img.planes[2];
      var k = 0;
      for (var r = 0; r < h; r++) {
        out.setRange(k, k + w, yp.bytes, r * yp.bytesPerRow);
        k += w;
      }
      final psU = u.bytesPerPixel ?? 1, psV = v.bytesPerPixel ?? 1;
      for (var r = 0; r < h ~/ 2; r++) {
        for (var c = 0; c < w ~/ 2; c++) {
          final iv = r * v.bytesPerRow + c * psV;
          final iu = r * u.bytesPerRow + c * psU;
          out[k++] = iv < v.bytes.length ? v.bytes[iv] : 128;
          out[k++] = iu < u.bytes.length ? u.bytes[iu] : 128;
        }
      }
    } else {
      return null;
    }
    return InputImage.fromBytes(
      bytes: out,
      metadata: InputImageMetadata(
        size: Size(w.toDouble(), h.toDouble()),
        rotation: rot,
        format: InputImageFormat.nv21,
        bytesPerRow: w,
      ),
    );
  }

  Future<void> _olahStream(CameraImage gambar) async {
    if (_sibuk || _mengambil || !widget.aktif || _modeFoto) return;
    _sibuk = true;
    try {
      final input = _keInput(gambar);
      if (input == null) return;
      final daftar = await _detStream.processImage(input);
      _frameTerbaca++;
      if (!mounted) return;
      final lebar = (gambar.width < gambar.height ? gambar.width : gambar.height).toDouble();
      if (_nilai(daftar, lebar, modeFoto: false)) {
        _mengambil = true;
        _cekStream?.cancel();
        final k = _kam!;
        await k.stopImageStream();
        HapticFeedback.mediumImpact();
        final foto = await k.takePicture();
        widget.onFoto(foto.path);
      }
    } catch (e) {
      _galatTerakhir = '$e';
    } finally {
      _sibuk = false;
    }
  }

  // ---------------- mode foto ----------------
  Future<void> _loopFoto() async {
    if (_loopFotoJalan) return;
    _loopFotoJalan = true;
    try {
      while (mounted && widget.aktif && _modeFoto && !_mengambil) {
        final k = _kam;
        if (k == null || !k.value.isInitialized) break;
        XFile foto;
        try {
          foto = await k.takePicture();
        } catch (e) {
          _galatTerakhir = '$e';
          await Future.delayed(const Duration(milliseconds: 500));
          continue;
        }
        if (!mounted || !widget.aktif || _mengambil) break;
        List<Face> daftar;
        try {
          daftar = await _detFoto.processImage(InputImage.fromFilePath(foto.path));
        } catch (e) {
          _galatTerakhir = '$e';
          _set('Pendeteksi wajah error — lihat keterangan kecil di bawah');
          continue;
        }
        if (!mounted || !widget.aktif) break;
        // Lebar foto tidak diketahui tanpa decode; pakai perkiraan dari
        // resolusi pratinjau (sisi pendek).
        final ps = k.value.previewSize;
        final lebar = ps == null ? 720.0 : (ps.width < ps.height ? ps.width : ps.height);
        if (_nilai(daftar, lebar, modeFoto: true)) {
          _mengambil = true;
          HapticFeedback.mediumImpact();
          widget.onFoto(foto.path);
          break;
        }
        try {
          File(foto.path).deleteSync();
        } catch (_) {}
      }
    } finally {
      _loopFotoJalan = false;
    }
  }

  @override
  void dispose() {
    _cekStream?.cancel();
    _kam?.dispose();
    _detStream.close();
    _detFoto.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = _kam;
    if (_galat != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.no_photography, color: Colors.white70, size: 64),
            const SizedBox(height: 12),
            Text(_galat!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 18)),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: _cobaLagi, icon: const Icon(Icons.refresh), label: const Text('Coba lagi')),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
              onPressed: () => Geolocator.openAppSettings(),
              icon: const Icon(Icons.settings),
              label: const Text('Buka pengaturan izin aplikasi'),
            ),
            const SizedBox(height: 8),
            const Text('Di pengaturan: Izin → Kamera → Izinkan', style: TextStyle(color: Colors.white54)),
          ]),
        ),
      );
    }
    if (k == null || !k.value.isInitialized) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, c) {
      final lebar = c.maxWidth * 0.78;
      return Stack(alignment: Alignment.center, children: [
        Positioned.fill(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: k.value.previewSize!.height,
              height: k.value.previewSize!.width,
              child: CameraPreview(k),
            ),
          ),
        ),
        IgnorePointer(
          child: Container(
            width: lebar,
            height: lebar * 1.3,
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white70, width: 4),
              borderRadius: BorderRadius.all(Radius.elliptical(lebar, lebar * 1.3)),
            ),
          ),
        ),
        Positioned(
          bottom: 20,
          left: 16,
          right: 16,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
              child: Text(widget.aktif ? _petunjuk : (widget.teksJeda ?? 'Memproses…'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 4),
            // Keterangan teknis kecil untuk diagnosa (dikirim ke admin kalau macet)
            Text(
              '${_modeFoto ? 'mode foto' : 'mode video ($_frameTerbaca frame)'}'
              '${_galatTerakhir != null ? ' · ${_galatTerakhir!.length > 90 ? _galatTerakhir!.substring(0, 90) : _galatTerakhir}' : ''}',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ]),
        ),
      ]);
    });
  }
}
