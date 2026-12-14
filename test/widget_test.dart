import 'package:flutter_test/flutter_test.dart';
import 'package:pillcounter/main.dart';

void main() {
  testWidgets('Pill Counter screen renders initial state', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('Pill Counter'), findsOneWidget);
    expect(find.text('Pilih gambar untuk mulai menghitung'), findsOneWidget);
    expect(find.text('Kamera'), findsOneWidget);
    expect(find.text('Galeri'), findsOneWidget);
  });
}
