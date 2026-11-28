import 'dart:async';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:material_ui/material_ui.dart';

/// Tantangan acak untuk memastikan yang di depan kamera wajah asli,
/// bukan foto/print. Hasilnya path foto selfie (JPEG) atau null kalau gagal.
enum _Tantangan { kedip, toleh, senyum }

const _teks = {
  _Tantangan.kedip: 'Kedipkan mata',
  _Tantangan.toleh: 'Tolehkan kepala ke kiri atau kanan',
  _Tantangan.senyum: 'Tersenyum',
};

class LayarLiveness extends StatefulWidget {
  final String judul;
  const LayarLiveness({super.key, required this.judul});

  @override
  State<LayarLiveness> createState() => _LayarLivenessState();
}

class _LayarLivenessState extends State<LayarLiveness> {
  CameraController? _kam;
  CameraDescription? _desc;
  final _detektor = FaceDetector(
    options: FaceDetectorOptions(
      enableClassification: true,
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: 0.3,
    ),
  );
  late final List<_Tantangan> _urutan;
  int _langkah = 0; // 0..n-1 tantangan, n = lihat lurus
  bool _sibuk = false;
  bool _selesai = false;
  String _pesan = 'Posisikan wajah di dalam lingkaran';
  Timer? _batasWaktu;

  // status kedip: harus terlihat mata terbuka → tertutup → terbuka
  int _fazaKedip = 0;
  int _frameLurus = 0;

  @override
  void initState() {
    super.initState();
    final semua = [..._Tantangan.values]..shuffle(Random.secure());
    _urutan = semua.take(2).toList();
    _mulai();
  }

  Future<void> _mulai() async {
    try {
      final kamera = await availableCameras();
      _desc = kamera.firstWhere((c) => c.lensDirection == CameraLensDirection.front,
          orElse: () => kamera.first);
      final k = CameraController(_desc!, ResolutionPreset.medium,
          enableAudio: false, imageFormatGroup: ImageFormatGroup.nv21);
      await k.initialize();
      await k.lockCaptureOrientation(DeviceOrientation.portraitUp);
      if (!mounted) return;
      setState(() => _kam = k);
      await k.startImageStream(_olah);
      _batasWaktu = Timer(const Duration(seconds: 40), () {
        if (!_selesai && mounted) Navigator.of(context).pop(null);
      });
    } catch (e) {
      if (mounted) setState(() => _pesan = 'Kamera tidak bisa dibuka: $e');
    }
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

  Future<void> _olah(CameraImage img) async {
    if (_sibuk || _selesai) return;
    _sibuk = true;
    try {
      final input = _keInput(img);
      if (input == null) return;
      final wajah = await _detektor.processImage(input);
      if (!mounted) return;
      if (wajah.isEmpty) {
        _set('Wajah tidak terlihat');
        return;
      }
      if (wajah.length > 1) {
        _set('Hanya boleh satu wajah di kamera');
        _reset();
        return;
      }
      final w = wajah.first;
      final kiri = w.leftEyeOpenProbability ?? -1;
      final kanan = w.rightEyeOpenProbability ?? -1;
      final senyum = w.smilingProbability ?? -1;
      final y = w.headEulerAngleY ?? 0;

      if (_langkah < _urutan.length) {
        final t = _urutan[_langkah];
        _set(_teks[t]!);
        var lolos = false;
        switch (t) {
          case _Tantangan.kedip:
            if (_fazaKedip == 0 && kiri > 0.7 && kanan > 0.7) _fazaKedip = 1;
            if (_fazaKedip == 1 && kiri >= 0 && kiri < 0.2 && kanan >= 0 && kanan < 0.2) _fazaKedip = 2;
            if (_fazaKedip == 2 && kiri > 0.7 && kanan > 0.7) lolos = true;
          case _Tantangan.toleh:
            lolos = y.abs() > 25;
          case _Tantangan.senyum:
            lolos = senyum > 0.8;
        }
        if (lolos) {
          HapticFeedback.lightImpact();
          _langkah++;
          _fazaKedip = 0;
        }
      } else {
        // Langkah akhir: hadap lurus, mata terbuka → ambil foto
        _set('Hadap lurus ke kamera…');
        if (y.abs() < 10 && kiri > 0.6 && kanan > 0.6) {
          _frameLurus++;
          if (_frameLurus >= 3) await _ambilFoto();
        } else {
          _frameLurus = 0;
        }
      }
    } catch (_) {
      // abaikan frame yang gagal diproses
    } finally {
      _sibuk = false;
    }
  }

  void _reset() {
    _langkah = 0;
    _fazaKedip = 0;
    _frameLurus = 0;
  }

  void _set(String p) {
    if (_pesan != p && mounted) setState(() => _pesan = p);
  }

  Future<void> _ambilFoto() async {
    _selesai = true;
    _batasWaktu?.cancel();
    final k = _kam!;
    await k.stopImageStream();
    final foto = await k.takePicture();
    if (mounted) Navigator.of(context).pop(foto.path);
  }

  @override
  void dispose() {
    _batasWaktu?.cancel();
    _kam?.dispose();
    _detektor.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = _kam;
    final total = _urutan.length + 1;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(title: Text(widget.judul)),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: k == null || !k.value.isInitialized
                  ? const CircularProgressIndicator()
                  : ClipOval(
                      child: SizedBox(
                        width: 280,
                        height: 360,
                        child: FittedBox(
                          fit: BoxFit.cover,
                          child: SizedBox(
                            width: k.value.previewSize!.height,
                            height: k.value.previewSize!.width,
                            child: CameraPreview(k),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(children: [
              LinearProgressIndicator(value: _langkah / total),
              const SizedBox(height: 16),
              Text(_pesan,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              const Text('Batas waktu 40 detik', style: TextStyle(color: Colors.white54)),
            ]),
          ),
        ],
      ),
    );
  }
}
