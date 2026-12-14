import 'dart:developer' as developer;
import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

/// Satu hasil deteksi: bounding box (dalam koordinat gambar asli) + confidence
class Detection {
  final double x1, y1, x2, y2;
  final double score;
  Detection(this.x1, this.y1, this.x2, this.y2, this.score);
}

class PillDetector {
  static const int inputSize = 640; // harus sama dengan imgsz saat export
  static const double confThreshold =
      0.62; // dinaikkan lagi dari 0.55 utk filter false positive di tepi kemasan
  static const double iouThreshold = 0.4; // NMS, sesuai training

  late Interpreter _interpreter;
  bool _isLoaded = false;

  Future<void> loadModel({
    String assetPath = 'assets/models/best.tflite',
  }) async {
    _interpreter = await Interpreter.fromAsset(assetPath);
    _isLoaded = true;

    final inputShape = _interpreter.getInputTensor(0).shape;
    final inputType = _interpreter.getInputTensor(0).type;
    final outputShape = _interpreter.getOutputTensor(0).shape;
    final outputType = _interpreter.getOutputTensor(0).type;
    developer.log('INPUT shape: $inputShape, type: $inputType');
    developer.log('OUTPUT shape: $outputShape, type: $outputType');
  }

  bool get isLoaded => _isLoaded;

  void close() {
    if (_isLoaded) _interpreter.close();
  }

  /// Jalankan deteksi pada gambar (dari file bytes, misal hasil kamera/gallery)
  /// Mengembalikan list Detection dalam koordinat gambar ASLI (bukan 640x640)
  Future<List<Detection>> detect(Uint8List imageBytes) async {
    if (!_isLoaded) {
      throw StateError('Model belum di-load. Panggil loadModel() dulu.');
    }

    final img.Image? original = img.decodeImage(imageBytes);
    if (original == null) {
      throw Exception('Gagal decode gambar');
    }

    final int origWidth = original.width;
    final int origHeight = original.height;

    // 1. Resize ke 640x640 (letterbox sederhana: langsung resize, cukup untuk kebanyakan kasus)
    final img.Image resized = img.copyResize(
      original,
      width: inputSize,
      height: inputSize,
    );

    // 2. Normalisasi ke float32 [0,1], shape [1, 3, 640, 640] (NCHW - channel duluan,
    //    sesuai shape asli model: cek log "INPUT shape" saat load model kalau modelmu beda)
    final List<List<List<double>>> channelsFirst = List.generate(
      3,
      (_) => List.generate(inputSize, (_) => List.filled(inputSize, 0.0)),
    );
    for (int y = 0; y < inputSize; y++) {
      for (int x = 0; x < inputSize; x++) {
        final pixel = resized.getPixel(x, y);
        channelsFirst[0][y][x] = pixel.r / 255.0; // channel R
        channelsFirst[1][y][x] = pixel.g / 255.0; // channel G
        channelsFirst[2][y][x] = pixel.b / 255.0; // channel B
      }
    }
    final input = [channelsFirst]; // bungkus jadi shape [1, 3, 640, 640]

    // 3. Siapkan output buffer.
    // Output YOLOv8/11 single-class biasanya shape [1, 5, 8400] -> (4 box + 1 class score)
    // Cek shape asli modelmu dengan: _interpreter.getOutputTensor(0).shape
    final outputShape = _interpreter.getOutputTensor(0).shape;
    final output = List.generate(
      outputShape[0],
      (_) => List.generate(
        outputShape[1],
        (_) => List.filled(outputShape[2], 0.0),
      ),
    );

    _interpreter.run(input, output);

    // 4. Decode output -> kandidat box (masih dalam skala 640x640)
    final int numBoxes = outputShape[2];

    // Kumpulkan kandidat mentah dulu (cx,cy,w,h asli) untuk deteksi skala
    final List<List<double>> rawCandidates = []; // [cx, cy, w, h, score]
    for (int i = 0; i < numBoxes; i++) {
      final double score =
          output[0][4][i]; // index 4 = confidence (single class)
      if (score < confThreshold) continue;

      rawCandidates.add([
        output[0][0][i], // cx
        output[0][1][i], // cy
        output[0][2][i], // w
        output[0][3][i], // h
        score,
      ]);
    }

    // Deteksi otomatis: kalau nilai cx/cy/w/h kebanyakan <= ~1.5, berarti model
    // mengeluarkan koordinat normalized (0-1), bukan skala piksel (0-640).
    // Kalau dibiarkan tanpa dikali inputSize, semua box akan menumpuk kecil
    // di pojok kiri-atas (persis gejala yang terlihat sebelum fix ini).
    bool isNormalized = true;
    for (final c in rawCandidates) {
      if (c[0] > 1.5 || c[1] > 1.5 || c[2] > 1.5 || c[3] > 1.5) {
        isNormalized = false;
        break;
      }
    }
    final double coordScale = isNormalized ? inputSize.toDouble() : 1.0;

    final List<Detection> candidates = [];
    for (final c in rawCandidates) {
      final double cx = c[0] * coordScale;
      final double cy = c[1] * coordScale;
      final double w = c[2] * coordScale;
      final double h = c[3] * coordScale;
      final double score = c[4];

      // Filter aspect ratio: pil berbentuk bulat, jadi box-nya harus
      // mendekati persegi. Box yang terlalu memanjang/kurus kemungkinan
      // besar false positive (misal pola di kemasan/background), bukan pil.
      if (w <= 0 || h <= 0) continue;
      final double aspectRatio = w / h;
      if (aspectRatio < 0.6 || aspectRatio > 1.6) continue;

      final double x1 = cx - w / 2;
      final double y1 = cy - h / 2;
      final double x2 = cx + w / 2;
      final double y2 = cy + h / 2;

      candidates.add(Detection(x1, y1, x2, y2, score));
    }

    // 5. Non-Max Suppression manual
    final List<Detection> kept = _nms(candidates, iouThreshold);
    developer.log(
      'Deteksi: isNormalized=$isNormalized, kandidat=${candidates.length}, setelah NMS=${kept.length}',
    );

    // 6. Skalakan balik ke ukuran gambar asli
    final double scaleX = origWidth / inputSize;
    final double scaleY = origHeight / inputSize;

    return kept
        .map(
          (d) => Detection(
            d.x1 * scaleX,
            d.y1 * scaleY,
            d.x2 * scaleX,
            d.y2 * scaleY,
            d.score,
          ),
        )
        .toList();
  }

  List<Detection> _nms(List<Detection> boxes, double iouThresh) {
    boxes.sort((a, b) => b.score.compareTo(a.score));
    final List<Detection> result = [];

    while (boxes.isNotEmpty) {
      final best = boxes.removeAt(0);
      result.add(best);
      boxes.removeWhere((b) => _iou(best, b) > iouThresh);
    }
    return result;
  }

  double _iou(Detection a, Detection b) {
    final double interX1 = max(a.x1, b.x1);
    final double interY1 = max(a.y1, b.y1);
    final double interX2 = min(a.x2, b.x2);
    final double interY2 = min(a.y2, b.y2);

    final double interArea =
        max(0, interX2 - interX1) * max(0, interY2 - interY1);

    final double areaA = (a.x2 - a.x1) * (a.y2 - a.y1);
    final double areaB = (b.x2 - b.x1) * (b.y2 - b.y1);

    final double unionArea = areaA + areaB - interArea;
    if (unionArea <= 0) return 0;
    return interArea / unionArea;
  }
}
