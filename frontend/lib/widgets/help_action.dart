import 'package:flutter/material.dart';

import '../config/theme.dart';
import '../screens/help_screen.dart';

class HelpAction extends StatelessWidget {
  const HelpAction({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: TextButton.icon(
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute<void>(builder: (_) => const HelpScreen()),
      ),
      icon: const Icon(Icons.help_outline_rounded, size: 18),
      label: const Text('Help'),
      style: TextButton.styleFrom(foregroundColor: AppTheme.textPrimary),
    ),
  );
}
