import 'package:flutter/material.dart';
import 'package:flutter_ui/screens/widgets/side_navigation.dart';
import 'package:flutter_ui/screens/widgets/status_panel.dart';

import '../services/engine_service.dart';

class HomeScreen extends StatefulWidget {
  final EngineService engine;

  const HomeScreen({
    super.key,
    required this.engine,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {

  bool connected = false;

  @override
  void initState() {
    super.initState();

    widget.engine.statusStream.listen((status) {
      setState(() {
        connected = status == EngineStatus.connected;
      });
    });
  }

  @override
Widget build(BuildContext context) {
  return Scaffold(
    body: Row(
      children: [

        // Left Navigation
        const SideNavigation(),

        // Main Content
        Expanded(
          child: Center(
            child: Text(
              connected
                  ? "🟢 Engine Connected"
                  : "🟠 Connecting Engine...",
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),

        // Right Status Panel
        StatusPanel(
          connected: connected,
        ),
      ],
    ),
  );
}
}