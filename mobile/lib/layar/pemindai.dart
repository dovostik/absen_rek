import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:material_ui/material_ui.dart';

/// Syarat posisi kepala sebelum foto diambil.
enum Pose { lurus, kiri, kanan }

/// Kamera depan yang terus memantau wajah. Foto diambil otomatis ketika:
/// tepat satu wajah, cukup dekat, posisi kepala sesuai, dan (opsional)
/// orangnya berkedip — tanda wajah asli, bukan foto/print.
class PemindaiWajah extends StatefulWidget {
  final bool aktif;
  final bool wajibKedip;
  final Pose pose;
  final void Function(String pathFoto) onFoto;
  final void Function(String petunjuk)? onPetunjuk;

  const PemindaiWajah({
    super.key,
    required this.aktif,
    required this.onFoto,
    this.wajibKedip = true,
    this.pose = Pose.lurus,
    this.onPetunjuk,
  });

  @override
  State<PemindaiWajah> createState() => _PemindaiWajahState();
}

class _PemindaiWajahState extends State<PemindaiWajah> {
  CameraController? _kam;
  CameraDescription? _desc;
  final _detektor = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast, minFaceSize: 0.25),
  );
  bool _sibuk = false;
  bool _mengambil = false;
  int _fazaKedip = 0; // 0 belum lihat mata terbuka, 1 terbuka, 2 tertutup, 3 kedip selesai
  int _frameOk = 0;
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
    if (widget.aktif && !old.aktif) _lanjut();
    if (widget.pose != old.pose) _reset();
  }

  Future<void> _mulai() async {
    try {
      final kamera = await availableCameras();
      _desc = kamera.firstWhere((c) => c.lensDirection == CameraLensDirection.front, orElse: () => kamera.first);
      final k = CameraController(_desc!, ResolutionPreset.high, enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await k.initialize();
      await k.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted) return;
      setState(() => _kam = k);
      if (widget.aktif) await k.startImageStream(_olah);
    } catch (e) {
      if (mounted) setState(() => _galat = 'Kamera tidak bisa dibuka: $e');
    }
  }

  Future<void> _lanjut() async {
    final k = _kam;
    if (k == null || k.value.isStreamingImages) return;
    _reset();
    _mengambil = false;
    await k.startImageStream(_olah);
  }

  void _reset() {
    _fazaKedip = 0;
    _frameOk = 0;
  }

  void _set(String p) {
    if (_petunjuk == p) return;
    _petunjuk = p;
    widget.onPetunjuk?.call(p);
    if (mounted) setState(() {});
  }

  InputImage? _keInput(CameraImage img) {
    final rot = InputImageRotationValue.fromRawValue(_desc!.sensorOrientation);
    final fmt = InputImageFormatValue.fromRawValue(img.format.raw);
    if (rot == null || fmt == null || img.planes.length != 1) return null;
    return InputImage.fromBytes(
      bytes: img.planes.first.bytes,
      metadata: InputImageMetadata(
        size: Size(img.width.toDouble(), img.height.toDouble()),
        rotation: rot,
        format: fmt,
        bytesPerRow: img.planes.first.bytesPerRow,
      ),
    );
  }

  bool _poseCocok(double y) => switch (widget.pose) {
        Pose.lurus => y.abs() < 12,
        Pose.kiri => y > 12 && y < 35,
        Pose.kanan => y < -12 && y > -35,
      };

  String get _teksPose => switch (widget.pose) {
        Pose.lurus => 'Hadap lurus ke kamera',
        Pose.kiri => 'Toleh sedikit ke satu sisi',
        Pose.kanan => 'Toleh sedikit ke sisi sebaliknya',
      };

  Future<void> _olah(CameraImage gambar) async {
    if (_sibuk || _mengambil || !widget.aktif) return;
    _sibuk = true;
    try {
      final input = _keInput(gambar);
      if (input == null) return;
      final daftar = await _detektor.processImage(input);
      if (!mounted) return;
      if (daftar.isEmpty) {
        _reset();
        return _set('Hadapkan wajah ke kamera');
      }
      if (daftar.length > 1) {
        _reset();
        return _set('Satu orang saja di depan kamera');
      }
      final w = daftar.first;
      // lebar gambar setelah diputar (portrait) = sisi pendek frame
      final lebar = gambar.width < gambar.height ? gambar.width : gambar.height;
      if (w.boundingBox.width < lebar * 0.28) {
        _reset();
        return _set('Mendekat ke kamera');
      }
      final y = w.headEulerAngleY ?? 0;
      final ki = w.leftEyeOpenProbability ?? -1, ka = w.rightEyeOpenProbability ?? -1;
      final terbuka = ki > 0.6 && ka > 0.6;
      final tertutup = ki >= 0 && ki < 0.25 && ka >= 0 && ka < 0.25;

      if (widget.wajibKedip && _fazaKedip < 3) {
        if (_fazaKedip == 0 && terbuka) _fazaKedip = 1;
        if (_fazaKedip == 1 && tertutup) _fazaKedip = 2;
        if (_fazaKedip == 2 && terbuka) _fazaKedip = 3;
        return _set(_fazaKedip == 0 ? 'Buka mata, lihat kamera' : 'Kedipkan mata');
      }
      if (!_poseCocok(y)) {
        _frameOk = 0;
        return _set(_teksPose);
      }
      if (!terbuka) return _set('Buka mata');
      _frameOk++;
      _set('Tahan…');
      if (_frameOk >= 2) await _ambil();
    } catch (_) {
      // abaikan frame gagal
    } finally {
      _sibuk = false;
    }
  }

  Future<void> _ambil() async {
    _mengambil = true;
    final k = _kam!;
    await k.stopImageStream();
    HapticFeedback.mediumImpact();
    final foto = await k.takePicture();
    widget.onFoto(foto.path);
  }

  @override
  void dispose() {
    _kam?.dispose();
    _detektor.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = _kam;
    if (_galat != null) return Center(child: Text(_galat!, style: const TextStyle(color: Colors.white)));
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
        // Bingkai oval panduan wajah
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
          bottom: 28,
          left: 16,
          right: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(14)),
            child: Text(widget.aktif ? _petunjuk : 'Memproses…',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w600)),
          ),
        ),
      ]);
    });
  }
}
