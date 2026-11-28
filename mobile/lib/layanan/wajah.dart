import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// Pengenalan wajah di HP (offline) dengan model FaceNet (TFLite).
/// Alur: foto → deteksi wajah (ML Kit) → potong & ubah ke 160×160 →
/// FaceNet → vektor 128 angka (dinormalisasi). Dua foto orang yang sama
/// menghasilkan vektor yang mirip (cosine similarity tinggi).
class PengenalWajah {
  PengenalWajah._();
  static final PengenalWajah i = PengenalWajah._();

  static const namaModel = 'facenet-160-128';
  Interpreter? _model;
  int _ukuran = 160;
  final _detektor = FaceDetector(
    options: FaceDetectorOptions(performanceMode: FaceDetectorMode.accurate, minFaceSize: 0.2),
  );

  Future<void> siapkan() async {
    if (_model != null) return;
    final m = await Interpreter.fromAsset('assets/model/facenet.tflite',
        options: InterpreterOptions()..threads = 4);
    final bentuk = m.getInputTensor(0).shape; // [1, 160, 160, 3]
    if (bentuk.length == 4) _ukuran = bentuk[1];
    _model = m;
  }

  /// Hasilkan embedding dari file foto. null kalau wajah tidak ditemukan
  /// atau ada lebih dari satu wajah.
  Future<HasilWajah?> dariFoto(String path) async {
    await siapkan();
    final wajah = await _detektor.processImage(InputImage.fromFilePath(path));
    if (wajah.length != 1) return null;
    final kotak = wajah.first.boundingBox;

    final bytes = await File(path).readAsBytes();
    var foto = img.decodeImage(bytes);
    if (foto == null) return null;
    foto = img.bakeOrientation(foto);

    // Perlebar kotak 15% supaya dagu & dahi ikut, lalu buat persegi
    final sisi = max(kotak.width, kotak.height) * 1.15;
    final cx = kotak.center.dx, cy = kotak.center.dy;
    final x = (cx - sisi / 2).clamp(0, foto.width - 1).toInt();
    final y = (cy - sisi / 2).clamp(0, foto.height - 1).toInt();
    final w = min(sisi.toInt(), foto.width - x);
    final h = min(sisi.toInt(), foto.height - y);
    if (w < 60 || h < 60) return null; // wajah terlalu kecil/jauh
    final potong = img.copyResize(img.copyCrop(foto, x: x, y: y, width: w, height: h),
        width: _ukuran, height: _ukuran, interpolation: img.Interpolation.linear);

    // Standarisasi per gambar (mean 0, std 1) seperti saat model dilatih
    final n = _ukuran * _ukuran * 3;
    final data = Float32List(n);
    var k = 0;
    for (final p in potong) {
      data[k++] = p.r.toDouble();
      data[k++] = p.g.toDouble();
      data[k++] = p.b.toDouble();
    }
    var rata = 0.0;
    for (final v in data) {
      rata += v;
    }
    rata /= n;
    var sd = 0.0;
    for (final v in data) {
      sd += (v - rata) * (v - rata);
    }
    sd = max(sqrt(sd / n), 1 / sqrt(n));
    for (var j = 0; j < n; j++) {
      data[j] = (data[j] - rata) / sd;
    }

    final keluar = _model!.getOutputTensor(0).shape; // [1, 128]
    final output = [List<double>.filled(keluar.last, 0)];
    _model!.run(data.reshape([1, _ukuran, _ukuran, 3]), output);
    final vektor = _normal(output.first);
    return HasilWajah(vektor, wajah.first);
  }

  static List<double> _normal(List<double> v) {
    final panjang = sqrt(v.fold<double>(0, (s, x) => s + x * x));
    return v.map((x) => x / (panjang == 0 ? 1 : panjang)).toList();
  }

  static double cosine(List<double> a, List<double> b) {
    if (a.length != b.length) return -1;
    var dot = 0.0, na = 0.0, nb = 0.0;
    for (var j = 0; j < a.length; j++) {
      dot += a[j] * b[j];
      na += a[j] * a[j];
      nb += b[j] * b[j];
    }
    return (na == 0 || nb == 0) ? -1 : dot / sqrt(na * nb);
  }
}

class HasilWajah {
  final List<double> vektor;
  final Face wajah;
  HasilWajah(this.vektor, this.wajah);
}

/// Hasil pencocokan 1:N terhadap semua karyawan terdaftar.
class Kecocokan {
  final String? karyawanId;
  final double skor; // skor terbaik
  final double skorKedua; // skor orang kedua terbaik
  Kecocokan(this.karyawanId, this.skor, this.skorKedua);
}

Kecocokan cocokkan(List<double> vektor, Map<String, List<List<double>>> template,
    {required double minSkor, required double selisihMin}) {
  String? terbaikId;
  var terbaik = -1.0, kedua = -1.0;
  template.forEach((id, daftar) {
    var s = -1.0;
    for (final t in daftar) {
      s = max(s, PengenalWajah.cosine(vektor, t));
    }
    if (s > terbaik) {
      kedua = terbaik;
      terbaik = s;
      terbaikId = id;
    } else if (s > kedua) {
      kedua = s;
    }
  });
  final lolos = terbaik >= minSkor && (terbaik - kedua) >= selisihMin;
  return Kecocokan(lolos ? terbaikId : null, terbaik, kedua);
}
