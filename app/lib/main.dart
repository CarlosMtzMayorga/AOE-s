import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ui/screens/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Force immersive Landscape mode ideal for mobile RTS controls
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const AgeOfRealmsApp());
}

class AgeOfRealmsApp extends StatelessWidget {
  const AgeOfRealmsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Age of Realms: Mythic Wars',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFC8A054),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF14100C),
        useMaterial3: true,
      ),
      home: const HomeScreen(),
    );
  }
}
