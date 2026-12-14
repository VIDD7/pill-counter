import 'dart:developer' as developer;
import 'dart:io';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import '../services/pill_detector.dart';

class PillCounterScreen extends StatefulWidget {
  const PillCounterScreen({super.key});

  @override
  State<PillCounterScreen> createState() => _PillCounterScreenState();
}

class _PillCounterScreenState extends State<PillCounterScreen> {
  final PillDetector _detector = PillDetector();
  final ImagePicker _picker = ImagePicker();

  File? _imageFile;
  List<Detection> _detections = [];
  bool _isLoading = false;
  int _imgWidth = 0;
  int _imgHeight = 0;
  String? _modelLoadError;

  @override
  void initState() {
    super.initState();
    _detector
        .loadModel()
        .then((_) {
          developer.log('Model berhasil di-load');
        })
        .catchError((e, stackTrace) {
          developer.log(
            'GAGAL load model: $e',
            error: e,
            stackTrace: stackTrace,
          );
          if (!mounted) return;
          setState(() {
            _modelLoadError = e.toString();
          });
        });
  }

  @override
  void dispose() {
    _detector.close();
    super.dispose();
  }

  Future<void> _pickAndDetect(ImageSource source) async {
    final XFile? picked = await _picker.pickImage(source: source);
    if (picked == null) return;

    setState(() {
      _isLoading = true;
      _detections = [];
    });

    try {
      final Uint8List bytes = await picked.readAsBytes();
      final decoded = await decodeImageFromList(bytes);

      final detections = await _detector.detect(bytes);

      setState(() {
        _imageFile = File(picked.path);
        _imgWidth = decoded.width;
        _imgHeight = decoded.height;
        _detections = detections;
        _isLoading = false;
      });
    } catch (e, stackTrace) {
      developer.log('GAGAL deteksi: $e', error: e, stackTrace: stackTrace);
      setState(() {
        _isLoading = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Gagal deteksi: $e'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 6),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Pill Counter')),
      body: SafeArea(
        child: Column(
          children: [
            if (_modelLoadError != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                color: Colors.red.shade100,
                child: Text(
                  'Model gagal dimuat: $_modelLoadError',
                  style: const TextStyle(color: Colors.red),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8.0),
                child: Center(
                  child: _isLoading
                      ? const CircularProgressIndicator()
                      : _imageFile == null
                      ? const Text('Pilih gambar untuk mulai menghitung')
                      : AspectRatio(
                          // AspectRatio otomatis fit ke ruang yang tersedia
                          // (lebar MAUPUN tinggi), tidak akan overflow ke bawah.
                          aspectRatio: _imgWidth / _imgHeight,
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              final double displayWidth = constraints.maxWidth;
                              final double displayHeight =
                                  constraints.maxHeight;
                              final double scale = displayWidth / _imgWidth;

                              return Stack(
                                children: [
                                  Image.file(_imageFile!, fit: BoxFit.fill),
                                  CustomPaint(
                                    size: Size(displayWidth, displayHeight),
                                    painter: BoxPainter(_detections, scale),
                                  ),
                                ],
                              );
                            },
                          ),
                        ),
                ),
              ),
            ),
            if (!_isLoading && _imageFile != null)
              Container(
                padding: const EdgeInsets.all(16),
                width: double.infinity,
                color: Colors.blue.shade50,
                child: Text(
                  'Jumlah pil terdeteksi: ${_detections.length}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => _pickAndDetect(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Kamera'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _pickAndDetect(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Galeri'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Menggambar bounding box hasil deteksi di atas gambar yang ditampilkan
class BoxPainter extends CustomPainter {
  final List<Detection> detections;
  final double scale;

  BoxPainter(this.detections, this.scale);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.red
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;

    for (int i = 0; i < detections.length; i++) {
      final d = detections[i];
      final rect = Rect.fromLTRB(
        d.x1 * scale,
        d.y1 * scale,
        d.x2 * scale,
        d.y2 * scale,
      );
      canvas.drawRect(rect, paint);

      // Nomor urut + confidence score, di pojok kiri-atas setiap box
      final textPainter = TextPainter(
        text: TextSpan(
          text: '${i + 1} (${d.score.toStringAsFixed(2)})',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();

      final labelBg = Rect.fromLTWH(
        rect.left,
        rect.top,
        textPainter.width + 4,
        textPainter.height + 2,
      );
      canvas.drawRect(labelBg, Paint()..color = Colors.red);
      textPainter.paint(canvas, Offset(rect.left + 2, rect.top + 1));
    }
  }

  @override
  bool shouldRepaint(covariant BoxPainter oldDelegate) => true;
}
