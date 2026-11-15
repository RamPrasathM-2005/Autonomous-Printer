import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Presentation only. Feeding paper never changes payment or release state.
class ReceiptPrinter extends StatefulWidget {
  final String amount;
  final String status;
  final Widget? receipt;
  final bool processing;

  const ReceiptPrinter({
    super.key,
    required this.amount,
    required this.status,
    this.receipt,
    this.processing = false,
  });

  @override
  State<ReceiptPrinter> createState() => _ReceiptPrinterState();
}

class _ReceiptPrinterState extends State<ReceiptPrinter>
    with SingleTickerProviderStateMixin {
  late final AnimationController _feed = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startFeed();
  }

  @override
  void didUpdateWidget(ReceiptPrinter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.receipt == null) {
      _started = false;
      _feed.reset();
    }
    _startFeed();
  }

  void _startFeed() {
    if (widget.receipt == null) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _started = true;
      _feed.value = 1;
    } else if (!_started) {
      _started = true;
      _feed.forward();
    }
  }

  @override
  void dispose() {
    _feed.dispose();
    super.dispose();
  }

  double _advance(double t) {
    if (t >= 1) return 1;
    final line = t * 12;
    return (line.floor() +
            Curves.easeInOut.transform(((line % 1) / .8).clamp(0.0, 1.0))) /
        12;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: LayoutBuilder(
          builder: (context, bounds) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.receipt != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: _feed,
                      child: Container(
                        key: const ValueKey('a4-document'),
                        width: double.infinity,
                        constraints: BoxConstraints(
                          minHeight:
                              math.max(0, bounds.maxWidth - 48) * 297 / 210,
                        ),
                        padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFEFB),
                          border: Border.all(color: const Color(0xFFD8DEE7)),
                        ),
                        child: widget.receipt,
                      ),
                      builder: (context, child) {
                        final progress = reduced ? 1.0 : _advance(_feed.value);
                        final sway =
                            math.sin(_feed.value * math.pi * 8) *
                            .004 *
                            (1 - progress);
                        return FractionalTranslation(
                          key: const ValueKey('upward-paper-feed'),
                          translation: Offset(0, 1 - progress),
                          child: Transform.rotate(
                            angle: sway,
                            alignment: Alignment.bottomCenter,
                            child: Opacity(
                              key: const ValueKey('document-reveal'),
                              opacity: .65 + .35 * progress,
                              child: ExcludeFocus(
                                excluding: progress < 1,
                                child: ExcludeSemantics(
                                  excluding: progress < 1,
                                  child: IgnorePointer(
                                    ignoring: progress < 1,
                                    child: child,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                )
              else
                const SizedBox(height: 48),
              // The fixed slot sits in front of the sheet throughout its upward feed.
              Transform.translate(
                offset: const Offset(0, -8),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF34435A), Color(0xFF172438)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF4F5F76)),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x30132443),
                        blurRadius: 24,
                        offset: Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 8,
                        margin: const EdgeInsets.symmetric(horizontal: 6),
                        decoration: const BoxDecoration(
                          color: Color(0xFF090F19),
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(3),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Achuppori',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          Text(
                            widget.amount,
                            style: const TextStyle(
                              color: Color(0xFFD2E2FA),
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Semantics(
                        liveRegion: true,
                        child: Row(
                          children: [
                            if (widget.processing && !reduced)
                              const SizedBox.square(
                                dimension: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF9CC4FF),
                                ),
                              )
                            else
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  color: Color(0xFF8DBAFF),
                                  shape: BoxShape.circle,
                                ),
                              ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                widget.status,
                                style: const TextStyle(
                                  color: Color(0xFFBDCDE4),
                                  fontSize: 12,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.print_outlined,
                              color: Color(0xFF8195B2),
                              size: 18,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
