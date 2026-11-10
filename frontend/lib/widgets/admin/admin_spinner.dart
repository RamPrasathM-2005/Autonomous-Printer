import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// Small spoke loader; animation stops when hidden or reduced motion is enabled.
class AdminSpinner extends StatefulWidget {
  final double size;
  final Color? color;
  final String label;
  const AdminSpinner({
    super.key,
    this.size = 20,
    this.color,
    this.label = 'Loading',
  });

  @override
  State<AdminSpinner> createState() => _AdminSpinnerState();
}

class _AdminSpinnerState extends State<AdminSpinner>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _controller.stop();
      _controller.value = 0;
    } else {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: widget.label,
    child: SizedBox.square(
      dimension: widget.size,
      child: CustomPaint(
        painter: _SpokePainter(_controller, widget.color ?? AppTheme.primary),
      ),
    ),
  );
}

class _SpokePainter extends CustomPainter {
  final Animation<double> rotation;
  final Color color;
  _SpokePainter(this.rotation, this.color) : super(repaint: rotation);

  @override
  void paint(Canvas canvas, Size size) {
    final diameter = math.min(size.width, size.height);
    final center = size.center(Offset.zero);
    final paint = Paint()
      ..strokeWidth = math.max(1.4, diameter * 0.075)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final angle = (i / 8 + rotation.value) * math.pi * 2;
      final direction = Offset(math.cos(angle), math.sin(angle));
      paint.color = color.withValues(alpha: color.a * (0.2 + i / 7 * 0.8));
      canvas.drawLine(
        center + direction * diameter * 0.27,
        center + direction * diameter * 0.44,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpokePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.rotation != rotation;
}
