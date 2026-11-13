import 'package:flutter/material.dart';

enum AdminTone { neutral, blue, success, warning, danger }

class AdminBadge extends StatelessWidget {
  final String label;
  final AdminTone tone;
  const AdminBadge(this.label, {super.key, this.tone = AdminTone.neutral});

  @override
  Widget build(BuildContext context) {
    final (foreground, background) = switch (tone) {
      AdminTone.blue => (const Color(0xFF1849A9), const Color(0xFFEFF4FF)),
      AdminTone.success => (const Color(0xFF067647), const Color(0xFFECFDF3)),
      AdminTone.warning => (const Color(0xFF93370D), const Color(0xFFFFF6ED)),
      AdminTone.danger => (const Color(0xFFB42318), const Color(0xFFFEF3F2)),
      AdminTone.neutral => (const Color(0xFF475467), const Color(0xFFF2F4F7)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: foreground.withValues(alpha: .12)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: foreground,
        ),
      ),
    );
  }
}

String adminStatusLabel(String status) {
  final text = status.toLowerCase().replaceAll('_', ' ');
  return text.isEmpty ? '-' : '${text[0].toUpperCase()}${text.substring(1)}';
}
