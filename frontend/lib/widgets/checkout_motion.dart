import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Presentation only: completion invokes the existing server-backed checkout.
class SlideToPay extends StatefulWidget {
  const SlideToPay({super.key, required this.onConfirm, this.enabled = true});
  final Future<void> Function() onConfirm;
  final bool enabled;
  @override
  State<SlideToPay> createState() => _SlideToPayState();
}

class _SlideToPayState extends State<SlideToPay> with TickerProviderStateMixin {
  static const _height = 58.0;
  static const _inset = 5.0;
  static const _knob = _height - _inset * 2;
  static const _threshold = .92;
  static const _track = Color(0xFF0E1629);
  static const _blue = Color(0xFF2F6BF2);
  static const _blueLight = Color(0xFF5B8DF6);

  late final AnimationController _travel = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  late final AnimationController _unfurl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
  );

  bool _submitting = false;
  bool _focused = false;
  bool _hovered = false;
  bool _dragging = false;
  bool _armed = false;
  bool get _enabled => widget.enabled && !_submitting;
  bool get _reduce => MediaQuery.disableAnimationsOf(context);

  Future<void> _confirm() async {
    if (!_enabled) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _submitting = true;
      _dragging = false;
      _armed = true;
    });
    try {
      if (_reduce) {
        _travel.value = 1;
        _unfurl.value = 1;
      } else {
        await _travel.animateTo(1, curve: Curves.easeOutCubic).orCancel;
        await _unfurl.forward().orCancel;
      }
      if (!mounted || !widget.enabled) return;
      await widget.onConfirm();
    } on TickerCanceled {
      // Leaving the screen cancels animation before any checkout is started.
    } finally {
      if (mounted) {
        _travel.value = 0;
        _unfurl.value = 0;
        setState(() {
          _submitting = false;
          _armed = false;
        });
      }
    }
  }

  void _reset() {
    setState(() {
      _dragging = false;
      _armed = false;
    });
    if (_reduce) {
      _travel.value = 0;
    } else {
      _travel.animateTo(
        0,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutBack,
      );
    }
  }

  @override
  void didUpdateWidget(SlideToPay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && !_submitting) {
      _travel.value = 0;
      _dragging = false;
      _armed = false;
    }
  }

  @override
  void dispose() {
    _travel.dispose();
    _unfurl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: FocusableActionDetector(
          enabled: _enabled,
          onShowFocusHighlight: (value) => setState(() => _focused = value),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
            SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
          },
          actions: {
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                _confirm();
                return null;
              },
            ),
          },
          child: Semantics(
            button: true,
            enabled: _enabled,
            label: 'Slide to pay',
            hint: 'Slide to the end, or activate to open checkout',
            onTap: _enabled ? _confirm : null,
            child: ExcludeSemantics(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final distance = (constraints.maxWidth - _knob - _inset * 2)
                      .clamp(1.0, double.infinity);
                  final rtl = Directionality.of(context) == TextDirection.rtl;
                  return AnimatedBuilder(
                    animation: Listenable.merge([_travel, _unfurl]),
                    builder: (context, _) => AnimatedOpacity(
                      opacity: _enabled || _submitting ? 1 : .45,
                      duration: _reduce
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      child: _buildTrack(distance, rtl),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrack(double distance, bool rtl) {
    final travel = _travel.value;
    final morph = Curves.easeOutCubic.transform(_unfurl.value);
    // One value controls offset and width: the far edge stays fixed.
    final x = distance * travel * (1 - morph);
    final width = _knob + distance * morph;
    final radius = BorderRadius.circular(_height / 2);
    // The handle turns blue over the last stretch of the slide.
    final tint = Curves.easeIn.transform(
      ((travel - .55) / .45).clamp(0.0, 1.0),
    );
    final done = _armed || _submitting;

    return Container(
      height: _height,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF162036), _track],
        ),
        boxShadow: [
          if (_focused)
            const BoxShadow(color: Color(0xFF93B4F5), spreadRadius: 3),
          const BoxShadow(
            color: Color(0x290B1220),
            blurRadius: 14,
            offset: Offset(0, 6),
          ),
        ],
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: Colors.white.withValues(alpha: .07)),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Stack(
          children: [
            PositionedDirectional(
              start: _knob + _inset,
              end: 12,
              top: 0,
              bottom: 0,
              child: Opacity(
                opacity: (1 - travel / .45).clamp(0.0, 1.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        'Slide to pay',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: .7),
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      rtl
                          ? Icons.keyboard_double_arrow_left_rounded
                          : Icons.keyboard_double_arrow_right_rounded,
                      size: 16,
                      color: Colors.white.withValues(alpha: .38),
                    ),
                  ],
                ),
              ),
            ),
            // Blue trail that fills behind the handle.
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: _inset + _knob + distance * travel,
              child: Opacity(
                opacity: (travel * 6).clamp(0.0, 1.0) * (1 - morph),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: LinearGradient(
                      begin: AlignmentDirectional.centerStart,
                      end: AlignmentDirectional.centerEnd,
                      colors: [
                        _blue.withValues(alpha: .14),
                        _blue.withValues(alpha: .38),
                        _blueLight.withValues(alpha: .62),
                      ],
                      stops: const [0, .6, 1],
                    ),
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              start: _inset + x,
              top: _inset,
              width: width,
              height: _knob,
              child: MouseRegion(
                onEnter: (_) => setState(() => _hovered = true),
                onExit: (_) => setState(() => _hovered = false),
                cursor: _enabled
                    ? (_dragging
                          ? SystemMouseCursors.grabbing
                          : SystemMouseCursors.grab)
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  key: const ValueKey('pay-slide-handle'),
                  onHorizontalDragStart: _enabled
                      ? (_) {
                          _travel.stop();
                          setState(() => _dragging = true);
                        }
                      : null,
                  onHorizontalDragUpdate: _enabled
                      ? (details) {
                          _travel.value =
                              (_travel.value +
                                      details.delta.dx *
                                          (rtl ? -1 : 1) /
                                          distance)
                                  .clamp(0.0, 1.0);
                          final armed = _travel.value >= _threshold;
                          if (armed != _armed) {
                            if (armed) HapticFeedback.selectionClick();
                            setState(() => _armed = armed);
                          }
                        }
                      : null,
                  onHorizontalDragCancel: _enabled ? _reset : null,
                  onHorizontalDragEnd: _enabled
                      ? (_) {
                          if (_travel.value >= _threshold) {
                            _confirm();
                          } else {
                            _reset();
                          }
                        }
                      : null,
                  child: AnimatedScale(
                    scale: _hovered && !_dragging && !_submitting ? 1.05 : 1,
                    duration: _reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    curve: Curves.easeOut,
                    child: _handle(tint, morph, done, rtl),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _handle(double tint, double morph, bool done, bool rtl) {
    final fill = Color.lerp(Colors.white, _blueLight, tint)!;
    final ink = Color.lerp(_track, Colors.white, tint)!;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(_knob / 2),
        boxShadow: [
          BoxShadow(
            color: Color.lerp(
              const Color(0x66000000),
              _blue.withValues(alpha: .55),
              tint,
            )!,
            blurRadius: 10 + 8 * tint,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Opacity(
            opacity: 1 - morph,
            child: AnimatedSwitcher(
              duration: _reduce
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: animation,
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Icon(
                done
                    ? Icons.check_rounded
                    : rtl
                    ? Icons.arrow_back_rounded
                    : Icons.arrow_forward_rounded,
                key: ValueKey(done),
                color: ink,
                size: 22,
              ),
            ),
          ),
          if (morph > .55)
            Opacity(
              opacity: ((morph - .55) / .45).clamp(0.0, 1.0),
              child: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_rounded, color: Colors.white, size: 18),
                      SizedBox(width: 8),
                      Text(
                        'Opening checkout',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CheckoutOverlay extends StatefulWidget {
  const CheckoutOverlay({
    super.key,
    required this.busy,
    required this.label,
    required this.child,
  });
  final bool busy;
  final String label;
  final Widget child;
  @override
  State<CheckoutOverlay> createState() => _CheckoutOverlayState();
}

class _CheckoutOverlayState extends State<CheckoutOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final AnimationController _drift = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  );
  bool _reduce = false;

  void _sync() {
    if (_reduce) {
      _reveal.value = widget.busy ? 1 : 0;
      _drift.stop();
    } else if (widget.busy) {
      _reveal.forward();
      if (!_drift.isAnimating) _drift.repeat(reverse: true);
    } else {
      _reveal.reverse();
      _drift.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(CheckoutOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy != oldWidget.busy) _sync();
  }

  @override
  void dispose() {
    _reveal.dispose();
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.busy,
    child: AnimatedBuilder(
      animation: _reveal,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_reveal.value);
        final visible = widget.busy || _reveal.value > 0;
        return Stack(
          children: [
            ExcludeFocus(
              excluding: visible,
              child: ExcludeSemantics(
                excluding: visible,
                child: IgnorePointer(ignoring: visible, child: widget.child),
              ),
            ),
            if (visible)
              Positioned.fill(
                child: BlockSemantics(
                  child: Stack(
                    children: [
                      ModalBarrier(
                        dismissible: false,
                        color: Color.fromRGBO(32, 47, 73, .18 * t),
                      ),
                      Positioned.fill(
                        child: ClipRect(
                          child: BackdropFilter(
                            filter: ImageFilter.blur(
                              sigmaX: 12 * t,
                              sigmaY: 12 * t,
                            ),
                            child: Center(
                              child: SingleChildScrollView(
                                padding: const EdgeInsets.all(24),
                                child: Opacity(
                                  opacity: t,
                                  child: Transform.translate(
                                    offset: Offset(0, 18 * (1 - t)),
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        maxWidth: 340,
                                      ),
                                      height: 60 + 112 * t,
                                      decoration: BoxDecoration(
                                        color: const Color(0xF5F9FBFF),
                                        borderRadius: BorderRadius.circular(
                                          30 - 6 * t,
                                        ),
                                        border: Border.all(
                                          color: const Color(0xCCFFFFFF),
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Color.fromRGBO(
                                              22,
                                              42,
                                              78,
                                              .14 * t,
                                            ),
                                            blurRadius: 48,
                                            offset: const Offset(0, 20),
                                          ),
                                        ],
                                      ),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(
                                          30 - 6 * t,
                                        ),
                                        child: Stack(
                                          children: [
                                            Positioned.fill(
                                              child: AnimatedBuilder(
                                                animation: _drift,
                                                builder: (context, _) =>
                                                    CustomPaint(
                                                      painter: _CheckoutGlow(
                                                        _reduce
                                                            ? .4
                                                            : _drift.value,
                                                        t,
                                                      ),
                                                    ),
                                              ),
                                            ),
                                            Center(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 22,
                                                    ),
                                                child: Semantics(
                                                  liveRegion: true,
                                                  label: widget.label,
                                                  child: ExcludeSemantics(
                                                    child: Row(
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      children: [
                                                        SizedBox(
                                                          width: 16,
                                                          height: 16,
                                                          child: _reduce
                                                              ? const SizedBox.shrink()
                                                              : const CircularProgressIndicator(
                                                                  strokeWidth:
                                                                      1.8,
                                                                  color: Color(
                                                                    0xFF4569AD,
                                                                  ),
                                                                ),
                                                        ),
                                                        const SizedBox(
                                                          width: 10,
                                                        ),
                                                        Flexible(
                                                          child: AnimatedSwitcher(
                                                            duration: _reduce
                                                                ? Duration.zero
                                                                : const Duration(
                                                                    milliseconds:
                                                                        300,
                                                                  ),
                                                            transitionBuilder: (child, animation) => AnimatedBuilder(
                                                              animation:
                                                                  animation,
                                                              builder: (context, _) => Opacity(
                                                                opacity:
                                                                    animation
                                                                        .value,
                                                                child: ImageFiltered(
                                                                  imageFilter:
                                                                      ImageFilter.blur(
                                                                        sigmaX:
                                                                            4 *
                                                                            (1 -
                                                                                animation.value),
                                                                        sigmaY:
                                                                            4 *
                                                                            (1 -
                                                                                animation.value),
                                                                      ),
                                                                  child: Transform.translate(
                                                                    offset: Offset(
                                                                      0,
                                                                      5 *
                                                                          (1 -
                                                                              animation.value),
                                                                    ),
                                                                    child:
                                                                        child,
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                            child: Text(
                                                              widget.label,
                                                              key: ValueKey(
                                                                widget.label,
                                                              ),
                                                              textAlign:
                                                                  TextAlign
                                                                      .center,
                                                              style: const TextStyle(
                                                                fontSize: 13,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w500,
                                                                color: Color(
                                                                  0xFF3D506F,
                                                                ),
                                                                decoration:
                                                                    TextDecoration
                                                                        .none,
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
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
              ),
          ],
        );
      },
    ),
  );
}

class _CheckoutGlow extends CustomPainter {
  const _CheckoutGlow(this.phase, this.reveal);
  final double phase;
  final double reveal;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 30);
    paint.color = const Color(0xFF8CAAEF).withValues(alpha: .32 * reveal);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * (.2 + phase * .13), size.height * .95),
        width: size.width * .85,
        height: size.height * .7,
      ),
      paint,
    );
    paint.color = const Color(0xFFA8D7E4).withValues(alpha: .38 * reveal);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * (.82 - phase * .1), size.height * 1.02),
        width: size.width * .8,
        height: size.height * .85,
      ),
      paint,
    );
    paint.color = const Color(0xFFC7C5EA).withValues(alpha: .26 * reveal);
    canvas.drawCircle(
      Offset(size.width * .55, size.height * (1.15 - phase * .15)),
      size.height * .38,
      paint,
    );
  }

  @override
  bool shouldRepaint(_CheckoutGlow oldDelegate) =>
      phase != oldDelegate.phase || reveal != oldDelegate.reveal;
}
