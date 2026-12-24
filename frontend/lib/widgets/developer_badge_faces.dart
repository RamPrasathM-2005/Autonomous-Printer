import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart'
    show Barcode, BarcodeBar, BarcodeQRCorrectionLevel;

import '../config/theme.dart';
import '../models/developer_profile.dart';

/// Colour pair used for a badge's strap and header band.
typedef BadgeColors = ({Color light, Color deep});

const badgePalette = <BadgeColors>[
  (light: Color(0xFF4A80E8), deep: Color(0xFF1A56DB)),
  (light: Color(0xFF34D399), deep: Color(0xFF059669)),
  (light: Color(0xFFFBBF24), deep: Color(0xFFE98A05)),
  (light: Color(0xFFB07BFA), deep: Color(0xFF7C3AED)),
  (light: Color(0xFFFB6F92), deep: Color(0xFFE11D55)),
];

const badgeShadow = Color(0xFF12305F);
const _slot = Color(0xFF132443);
const _darkSteel = Color(0xFF66748A);
const _steel = [Color(0xFFF7F9FC), Color(0xFFB4BECD), Color(0xFF8793A6)];

class BadgeFront extends StatelessWidget {
  const BadgeFront({
    super.key,
    required this.developer,
    required this.index,
    required this.colors,
  });

  final DeveloperProfile developer;
  final int index;
  final BadgeColors colors;

  @override
  Widget build(BuildContext context) {
    final code = 'ACH-${(index + 1).toString().padLeft(3, '0')}';
    return _BadgeSurface(
      colors: colors,
      bandHeight: 80,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 36, 12, 10),
        child: Column(
          children: [
            DeveloperPortrait(developer: developer),
            const SizedBox(height: 8),
            _FitLine(
              developer.name,
              const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 2),
            _FitLine(
              developer.role,
              const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            _FitLine(
              'ACHUPPORI · ${developer.team.toUpperCase()}',
              const TextStyle(
                fontSize: 9.5,
                letterSpacing: 1.6,
                fontWeight: FontWeight.w700,
                color: AppTheme.textMuted,
              ),
            ),
            const Spacer(),
            const CustomPaint(size: Size(168, 1), painter: _DashPainter()),
            const SizedBox(height: 9),
            CustomPaint(
              size: const Size(164, 28),
              painter: _CodePainter(Barcode.code128(), code),
            ),
            const SizedBox(height: 4),
            Text(
              code,
              style: const TextStyle(
                fontSize: 9,
                letterSpacing: 3,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class BadgeBack extends StatelessWidget {
  const BadgeBack({
    super.key,
    required this.developer,
    required this.colors,
    required this.onOpenLink,
  });

  final DeveloperProfile developer;
  final BadgeColors colors;
  final ValueChanged<String> onOpenLink;

  @override
  Widget build(BuildContext context) {
    final email = developer.email == null
        ? null
        : Uri(scheme: 'mailto', path: developer.email).toString();
    final qrTarget = developer.githubUrl ?? email;
    return _BadgeSurface(
      colors: colors,
      bandHeight: 44,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 54, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _FitLine(
              developer.name,
              const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            _FitLine(
              developer.role,
              const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textMuted,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              developer.summary,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  for (final skill in developer.skills) _SkillChip(skill),
                ],
              ),
            ),
            const Spacer(),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _BadgeLink(
                        label: 'Email',
                        icon: Icons.mail_outline_rounded,
                        url: email,
                        onOpen: onOpenLink,
                      ),
                      _BadgeLink(
                        label: 'GitHub',
                        icon: Icons.north_east_rounded,
                        url: developer.githubUrl,
                        onOpen: onOpenLink,
                      ),
                    ],
                  ),
                ),
                if (qrTarget != null)
                  CustomPaint(
                    size: const Size.square(72),
                    painter: _CodePainter(
                      Barcode.qrCode(
                        errorCorrectLevel: BarcodeQRCorrectionLevel.low,
                      ),
                      qrTarget,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// White card face with a striped colour band, punched slot and soft sheen.
class _BadgeSurface extends StatelessWidget {
  const _BadgeSurface({
    required this.colors,
    required this.bandHeight,
    required this.child,
  });

  final BadgeColors colors;
  final double bandHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => MediaQuery.withNoTextScaling(
    child: CustomPaint(
      painter: _SurfacePainter(colors, bandHeight),
      child: Material(type: MaterialType.transparency, child: child),
    ),
  );
}

class _FitLine extends StatelessWidget {
  const _FitLine(this.text, this.style);

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, style: style),
  );
}

class _SkillChip extends StatelessWidget {
  const _SkillChip(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(right: 6),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: AppTheme.primarySurface,
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: AppTheme.primaryBorder),
    ),
    child: Text(
      label,
      style: const TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w600,
        color: AppTheme.textSecondary,
      ),
    ),
  );
}

class DeveloperPortrait extends StatelessWidget {
  const DeveloperPortrait({super.key, required this.developer, this.size = 92});

  final DeveloperProfile developer;

  /// Photo diameter, without the white frame around it.
  final double size;

  @override
  Widget build(BuildContext context) {
    final crop = developer.portrait;
    final width = size / crop.span;
    return Container(
      width: size + 8,
      height: size + 8,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWhite,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: badgeShadow.withValues(alpha: 0.2),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipOval(
        child: ColoredBox(
          color: AppTheme.primarySurface,
          child: Stack(
            children: [
              Positioned(
                left: size / 2 - crop.centerX * width,
                top: size / 2 - crop.centerY * width,
                width: width,
                child: Image.asset(
                  developer.imageAsset,
                  fit: BoxFit.fitWidth,
                  filterQuality: FilterQuality.medium,
                  excludeFromSemantics: true,
                  errorBuilder: (_, error, stackTrace) =>
                      Icon(Icons.person_outline, size: size / 2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Contact entry; inactive until the developer's details are available.
class _BadgeLink extends StatelessWidget {
  const _BadgeLink({
    required this.label,
    required this.icon,
    required this.url,
    required this.onOpen,
  });

  final String label;
  final IconData icon;
  final String? url;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final target = url;
    return TextButton.icon(
      onPressed: target == null ? null : () => onOpen(target),
      icon: Icon(icon, size: 14),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: AppTheme.textPrimary,
        disabledForegroundColor: AppTheme.textMuted.withValues(alpha: 0.45),
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        textStyle: const TextStyle(
          fontFamily: AppTheme.userFont,
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SurfacePainter extends CustomPainter {
  const _SurfacePainter(this.colors, this.bandHeight);

  final BadgeColors colors;
  final double bandHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final card = Offset.zero & size;
    canvas.drawRect(
      card,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppTheme.surfaceWhite, Color(0xFFF5F8FE)],
        ).createShader(card),
    );
    // Diagonal sheen, like light catching a laminated card.
    canvas.drawRect(
      card,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment(-0.7, -0.5),
          end: Alignment(0.7, 0.5),
          stops: [0.42, 0.52, 0.56, 0.66],
          colors: [
            Color(0x001A56DB),
            Color(0x121A56DB),
            Color(0x0C1A56DB),
            Color(0x001A56DB),
          ],
        ).createShader(card),
    );

    final band = Rect.fromLTWH(0, 0, size.width, bandHeight);
    canvas.save();
    canvas.clipRect(band);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [colors.light, colors.deep],
        ).createShader(band),
    );
    final stripe = Paint()
      ..color = Colors.white.withValues(alpha: 0.2)
      ..strokeWidth = 1;
    for (var x = -bandHeight; x < size.width; x += 13) {
      canvas.drawLine(Offset(x, bandHeight), Offset(x + bandHeight, 0), stripe);
    }
    canvas.restore();

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(size.width / 2, 20),
          width: 50,
          height: 9,
        ),
        const Radius.circular(5),
      ),
      Paint()..color = _slot,
    );
  }

  @override
  bool shouldRepaint(_SurfacePainter old) =>
      old.colors != colors || old.bandHeight != bandHeight;
}

class _DashPainter extends CustomPainter {
  const _DashPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppTheme.primaryBorder
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 6) {
      canvas.drawLine(Offset(x, 0), Offset(x + 3, 0), paint);
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => false;
}

/// Draws a scannable barcode or QR code.
class _CodePainter extends CustomPainter {
  const _CodePainter(this.barcode, this.data);

  final Barcode barcode;
  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (final part in barcode.make(
      data,
      width: size.width,
      height: size.height,
    )) {
      if (part is BarcodeBar && part.black) {
        path.addRect(
          Rect.fromLTWH(part.left, part.top, part.width, part.height),
        );
      }
    }
    canvas.drawPath(path, Paint()..color = AppTheme.textPrimary);
  }

  @override
  bool shouldRepaint(_CodePainter old) => old.data != data;
}

/// Ring, woven strap, crimp, reel and cord between the rail and the card.
class LanyardPainter extends CustomPainter {
  const LanyardPainter({
    required this.colors,
    required this.railY,
    required this.cardTop,
    required this.pull,
  });

  final BadgeColors colors;
  final double railY;
  final double cardTop;
  final double pull;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    final reelY = cardTop - 42;
    final strap = Rect.fromLTRB(x - 8, railY + 12, x + 8, reelY - 22);

    canvas.drawRect(
      strap.shift(const Offset(3, 4)),
      Paint()
        ..color = badgeShadow.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawRect(
      strap,
      Paint()
        ..shader = LinearGradient(
          colors: [colors.deep, colors.light, colors.deep],
        ).createShader(strap),
    );
    canvas.save();
    canvas.clipRect(strap);
    final weave = Paint()
      ..color = Colors.white.withValues(alpha: 0.32)
      ..strokeWidth = 0.9;
    for (var y = strap.top - 16; y < strap.bottom; y += 5) {
      canvas.drawLine(
        Offset(strap.left, y),
        Offset(strap.right, y + 16),
        weave,
      );
      canvas.drawLine(
        Offset(strap.right, y),
        Offset(strap.left, y + 16),
        weave,
      );
    }
    canvas.restore();

    final ring = Paint()
      ..color = const Color(0xFF7C899D)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(x - 6, railY - 13, x + 6, railY + 13),
        const Radius.circular(6),
      ),
      ring,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, railY + 12), width: 24, height: 7),
        const Radius.circular(4),
      ),
      ring,
    );

    // Cord pays out of the reel as the badge is pulled.
    canvas.drawLine(
      Offset(x, reelY),
      Offset(x, cardTop + pull - 8),
      Paint()
        ..color = _darkSteel
        ..strokeWidth = 1.8,
    );

    final crimp = Rect.fromCenter(
      center: Offset(x, reelY - 19),
      width: 22,
      height: 9,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(crimp, const Radius.circular(2)),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF8793A6), Color(0xFFF7F9FC), Color(0xFF8793A6)],
        ).createShader(crimp),
    );

    final center = Offset(x, reelY);
    canvas.drawCircle(
      center.translate(1, 4),
      16,
      Paint()
        ..color = badgeShadow.withValues(alpha: 0.22)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    canvas.drawCircle(
      center,
      16,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _steel,
        ).createShader(Rect.fromCircle(center: center, radius: 16)),
    );
    canvas.drawCircle(
      center,
      8,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomRight,
          end: Alignment.topLeft,
          colors: _steel,
        ).createShader(Rect.fromCircle(center: center, radius: 8)),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: center, width: 4, height: 10),
        const Radius.circular(2),
      ),
      Paint()..color = _darkSteel,
    );
  }

  @override
  bool shouldRepaint(LanyardPainter old) =>
      old.pull != pull ||
      old.cardTop != cardTop ||
      old.railY != railY ||
      old.colors != colors;
}

/// Metal clip gripping the card through its slot.
class BadgeClipPainter extends CustomPainter {
  const BadgeClipPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2;
    const metal = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF8190A6), Color(0xFF44516A)],
    );
    final tongue = Rect.fromLTRB(x - 10, 20, x + 10, 33);
    canvas.drawRRect(
      RRect.fromRectAndRadius(tongue, const Radius.circular(2)),
      Paint()..shader = metal.createShader(tongue),
    );
    final jaw = Path()
      ..moveTo(x - 14, 4)
      ..lineTo(x + 14, 4)
      ..lineTo(x + 26, 19)
      ..lineTo(x + 24, 24)
      ..lineTo(x - 24, 24)
      ..lineTo(x - 26, 19)
      ..close();
    canvas.drawShadow(jaw, badgeShadow, 2, false);
    canvas.drawPath(jaw, Paint()..shader = metal.createShader(jaw.getBounds()));
    canvas.drawLine(
      Offset(x - 12, 6),
      Offset(x + 12, 6),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.6)
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(Offset(x, 12), 3.4, Paint()..color = _slot);
  }

  @override
  bool shouldRepaint(BadgeClipPainter old) => false;
}

/// Point on the ring at [angle] from the front: sideways position and depth,
/// each from -1 to 1. Flatter than a circle along the front and back, which
/// spaces the badges evenly there and keeps the two rows apart.
Offset ringPoint(double angle) {
  const spread = 0.95;
  const flatness = 5.0;
  return Offset(
    math.asin(spread * math.sin(angle)) / math.asin(spread),
    math.atan(flatness * math.cos(angle)) / math.atan(flatness),
  );
}

/// One half of the circular steel rail, thicker towards the viewer.
class RingRailPainter extends CustomPainter {
  const RingRailPainter({
    required this.radius,
    required this.rise,
    required this.centerY,
    required this.scale,
    required this.front,
  });

  final double radius;
  final double rise;
  final double centerY;
  final double scale;
  final bool front;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, centerY * scale);
    canvas.scale(scale);
    const steps = 72;
    Offset point(int i) {
      final angle = math.pi * (i / steps - 0.5) + (front ? 0 : math.pi);
      final Offset(dx: side, dy: depth) = ringPoint(angle);
      return Offset(side * radius, depth * rise);
    }

    double tubeAt(int i) =>
        9 + 3 * math.sin(math.pi * i / steps) * (front ? 1 : -1);

    if (front) {
      canvas.drawPath(
        Path()..addPolygon([
          for (var i = 0; i <= steps; i++) point(i) + const Offset(0, 10),
        ], false),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..color = badgeShadow.withValues(alpha: 0.16)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }

    for (final (width, lift, color) in const [
      (1.0, 0.0, Color(0xFF8592A6)),
      (0.74, -0.8, Color(0xFFC6CFDC)),
      (0.3, -2.2, Color(0xFFFFFFFF)),
    ]) {
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..color = color;
      for (var i = 0; i < steps; i++) {
        final from = point(i);
        final tube = tubeAt(i);
        paint.strokeWidth = tube * width;
        final shift = Offset(0, lift * tube / 12);
        canvas.drawLine(from + shift, point(i + 1) + shift, paint);
      }
    }
  }

  @override
  bool shouldRepaint(RingRailPainter old) =>
      old.radius != radius || old.rise != rise || old.scale != scale;
}
