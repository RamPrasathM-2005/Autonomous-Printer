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
    duration: const Duration(milliseconds: 1750),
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

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF152A48),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFF354E70)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x20132443),
                blurRadius: 24,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
                child: Row(
                  children: [
                    const Icon(
                      Icons.document_scanner_outlined,
                      size: 20,
                      color: Color(0xFFA9CCFF),
                    ),
                    const SizedBox(width: 10),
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
              ),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFE6EDF5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF6D85A6)),
                ),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final inset = constraints.maxWidth >= 400 ? 22.0 : 0.0;
                    return Padding(
                      padding: EdgeInsets.symmetric(horizontal: inset),
                      child: Stack(
                        children: [
                          Container(
                            key: const ValueKey('a4-document'),
                            width: double.infinity,
                            constraints: BoxConstraints(
                              minHeight:
                                  (constraints.maxWidth - inset * 2) *
                                  297 /
                                  210,
                            ),
                            padding: EdgeInsets.all(
                              constraints.maxWidth >= 400 ? 28 : 16,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFCCD6E3),
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x17132443),
                                  blurRadius: 8,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            child: widget.receipt != null
                                ? AnimatedBuilder(
                                    animation: _feed,
                                    child: widget.receipt,
                                    builder: (context, child) => Opacity(
                                      key: const ValueKey('document-reveal'),
                                      opacity: reduced
                                          ? 1
                                          : .25 +
                                                .75 *
                                                    Curves.easeOut.transform(
                                                      _feed.value,
                                                    ),
                                      child: ExcludeFocus(
                                        excluding: _feed.value < 1,
                                        child: ExcludeSemantics(
                                          excluding: _feed.value < 1,
                                          child: IgnorePointer(
                                            ignoring: _feed.value < 1,
                                            child: child,
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : const _DocumentPlaceholder(),
                          ),
                          if (widget.receipt != null && !reduced)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedBuilder(
                                  animation: _feed,
                                  builder: (context, _) => _feed.value >= 1
                                      ? const SizedBox.shrink()
                                      : CustomPaint(
                                          painter: _ScanLight(_feed.value),
                                        ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
                child: Semantics(
                  liveRegion: true,
                  child: Row(
                    children: [
                      if (widget.processing && !reduced)
                        const SizedBox.square(
                          dimension: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF9CC4FF),
                          ),
                        )
                      else
                        const Icon(
                          Icons.circle,
                          size: 7,
                          color: Color(0xFF8DBAFF),
                        ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.status,
                          style: const TextStyle(
                            color: Color(0xFFD8E5FA),
                            fontSize: 12,
                          ),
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

class _DocumentPlaceholder extends StatelessWidget {
  const _DocumentPlaceholder();
  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Icon(
          Icons.description_outlined,
          color: Color(0xFF9AAEC9),
          size: 30,
        ),
        const SizedBox(height: 32),
        for (final width in [0.7, 1.0, 1.0, 0.85, 1.0, 0.6])
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: FractionallySizedBox(
              widthFactor: width,
              child: Container(height: 7, color: const Color(0xFFEDF1F7)),
            ),
          ),
      ],
    ),
  );
}

class _ScanLight extends CustomPainter {
  final double progress;
  const _ScanLight(this.progress);
  @override
  void paint(Canvas canvas, Size size) {
    final y = Curves.easeInOut.transform(progress) * size.height;
    final rect = Rect.fromLTRB(
      0,
      (y - 34).clamp(0, size.height),
      size.width,
      y,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x001A56DB), Color(0x301A56DB)],
        ).createShader(rect),
    );
    canvas.drawLine(
      Offset(0, y),
      Offset(size.width, y),
      Paint()
        ..color = const Color(0xFF699FF1)
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_ScanLight oldDelegate) =>
      oldDelegate.progress != progress;
}
