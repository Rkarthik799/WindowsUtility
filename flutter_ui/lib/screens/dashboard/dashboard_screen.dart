import 'package:flutter/material.dart';

class DashboardScreen extends StatelessWidget {
  final bool connected;

  const DashboardScreen({
    super.key,
    required this.connected,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Card(
        elevation: 4,
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [

              Icon(
                connected
                    ? Icons.check_circle
                    : Icons.sync,
                size: 70,
                color: connected
                    ? Colors.green
                    : Colors.orange,
              ),

              const SizedBox(height: 20),

              Text(
                connected
                    ? "Engine Connected"
                    : "Connecting Engine...",
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                ),
              ),

              const SizedBox(height: 10),

              Text(
                connected
                    ? "Ready"
                    : "Waiting for engine...",
              ),
            ],
          ),
        ),
      ),
    );
  }
}