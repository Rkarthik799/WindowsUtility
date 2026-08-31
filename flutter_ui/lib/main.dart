import 'dart:async';

import 'package:flutter/material.dart';

import 'core/app_theme.dart';
import 'screens/app_shell.dart';
import 'services/engine_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const WindowsUtilityApp());
}

class WindowsUtilityApp extends StatefulWidget {
  const WindowsUtilityApp({super.key});

  @override
  State<WindowsUtilityApp> createState() => _WindowsUtilityAppState();
}

class _WindowsUtilityAppState extends State<WindowsUtilityApp>
    with WidgetsBindingObserver {
  late final EngineService engine;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    engine = EngineService();
    unawaited(engine.start());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) unawaited(engine.close());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(engine.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Luma · Windows Utility',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: AppShell(engine: engine),
    );
  }
}
