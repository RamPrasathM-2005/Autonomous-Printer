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

  double _paperPosition(double value) {
    if (value >= 1) return 1;
    final step = value * 10;
    final fraction = ((step - step.floor()) / .72).clamp(0.0, 1.0);
    return (step.floor() + Curves.easeInOut.transform(fraction)) / 10;
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF263C61), Color(0xFF132443)],
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: const Color(0xFF405475)),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x25132443),
                    blurRadius: 24,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.print_outlined,
                        color: Color(0xFFB9D0FF),
                        size: 22,
                      ),
                      SizedBox(width: 10),
                      Text(
                        'Achuppori',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0B182F),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF344969)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'PRINT ORDER',
                          style: TextStyle(
                            color: Color(0xFFA8BBDD),
                            fontSize: 11,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.amount,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Semantics(
                          liveRegion: true,
                          child: Row(
                            children: [
                              if (widget.processing &&
                                  !MediaQuery.disableAnimationsOf(context))
                                const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFF90B8FF),
                                  ),
                                )
                              else
                                Icon(
                                  widget.processing
                                      ? Icons.more_horiz
                                      : Icons.receipt_long_outlined,
                                  size: 18,
                                  color: const Color(0xFF90B8FF),
                                ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.status,
                                  style: const TextStyle(
                                    color: Color(0xFFD8E5FC),
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    height: 8,
                    margin: const EdgeInsets.symmetric(horizontal: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF060E1D),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.receipt != null)
              Transform.translate(
                offset: const Offset(0, -12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: AnimatedBuilder(
                    animation: _feed,
                    child: ClipPath(
                      clipper: const _PaperEdge(),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.fromLTRB(22, 28, 22, 30),
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0xFFF5F6F8),
                              Colors.white,
                              Color(0xFFFAFAFB),
                            ],
                          ),
                        ),
                        child: widget.receipt,
                      ),
                    ),
                    builder: (context, child) => ClipRect(
                      child: Align(
                        alignment: Alignment.topCenter,
                        heightFactor: _paperPosition(_feed.value),
                        child: FractionalTranslation(
                          translation: Offset(
                            0,
                            _paperPosition(_feed.value) - 1,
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
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PaperEdge extends CustomClipper<Path> {
  const _PaperEdge();
  @override
  Path getClip(Size size) {
    final path = Path()
      ..lineTo(size.width, 0)
      ..lineTo(size.width, size.height - 5);
    const teeth = 32;
    for (var i = teeth * 2; i >= 0; i--) {
      path.lineTo(
        size.width * i / (teeth * 2),
        size.height - (i.isEven ? 5 : 0),
      );
    }
    return path..close();
  }

  @override
  bool shouldReclip(_PaperEdge oldClipper) => false;
}
