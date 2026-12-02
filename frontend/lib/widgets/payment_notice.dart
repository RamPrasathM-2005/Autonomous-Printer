import 'package:flutter/material.dart';

import '../config/theme.dart';

enum PaymentNoticeKind {
  update('Order update', Icons.info_outline),
  unavailable('Checkout unavailable', Icons.warning_amber_rounded),
  incomplete('Payment not completed', Icons.info_outline),
  pending('Payment pending', Icons.schedule),
  unknown('Payment status unknown', Icons.warning_amber_rounded),
  failed('Payment failed', Icons.warning_amber_rounded),
  review('Payment needs review', Icons.warning_amber_rounded),
  refunded('Payment refunded', Icons.info_outline);

  const PaymentNoticeKind(this.title, this.icon);
  final String title;
  final IconData icon;

  static PaymentNoticeKind fromStatus(Object? status) => switch (status) {
    'FAILED' => failed,
    'REVIEW_REQUIRED' => review,
    'REFUNDED' => refunded,
    'NOT_ATTEMPTED' || 'NOT_STARTED' => incomplete,
    'CANCELLED' || 'EXPIRED' => update,
    _ => pending,
  };
}

class PaymentNotice extends StatelessWidget {
  const PaymentNotice({super.key, required this.kind, required this.message});
  final PaymentNoticeKind kind;
  final String message;

  @override
  Widget build(BuildContext context) {
    final (foreground, background) = switch (kind) {
      PaymentNoticeKind.failed => (AppTheme.danger, AppTheme.dangerSurface),
      PaymentNoticeKind.unavailable ||
      PaymentNoticeKind.unknown ||
      PaymentNoticeKind.review => (AppTheme.warning, AppTheme.warningSurface),
      _ => (AppTheme.info, AppTheme.infoSurface),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(kind.icon, color: foreground, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kind.title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  Text(
                    message,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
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
