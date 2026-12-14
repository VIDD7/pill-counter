import 'package:material_ui/material_ui.dart';
import 'screens/pill_counter_screen.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(title: 'Pill Counter', home: const PillCounterScreen());
  }
}
