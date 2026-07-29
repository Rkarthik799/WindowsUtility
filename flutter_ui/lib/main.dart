import 'package:flutter/material.dart';

import 'services/engine_service.dart';
import 'screens/home_screen.dart';

void main() {
  runApp(const MyApp());
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final engine = EngineService();

  @override
  void initState() {
    super.initState();

    engine.start().then((_) {
      Future.delayed(const Duration(seconds: 1), () {
        engine.sendPing();
      });
    });
  }

  @override
  void dispose() {
    engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: HomeScreen(engine: engine),
    );
  }
}
