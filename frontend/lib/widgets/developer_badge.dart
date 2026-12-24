import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../config/theme.dart';
import '../models/developer_profile.dart';
import 'developer_badge_faces.dart';

const _restTilts = [-0.022, 0.018, -0.028, 0.024, -0.014, 0.02, -0.018, 0.03];
const _strapDrops = [0.0, 11.0, -6.0, 6.0, 12.0, -2.0, 9.0, 2.0];

/// An ID badge hanging from the team rail. It swings as the pointer brushes
/// past, stretches when pulled, and flips to show contact details.
class DeveloperBadge extends StatefulWidget {
  const DeveloperBadge({
    super.key,
    required this.developer,
    required this.index,
    required this.flipped,
    required this.touchPull,
    required this.onFlip,
    required this.onHovered,
    required this.onFocused,
    required this.onOpenLink,
  });

  static const cardSize = Size(200, 316);

  /// Vertical centre of the rail inside the badge's box.
  static const railY = 20.0;
  static const height = 490.0;
  static const width = 240.0;

  final DeveloperProfile developer;
  final int index;
  final bool flipped;

  /// Allows pulling by touch; off where it would block page scrolling.
  final bool touchPull;
  final VoidCallback onFlip;
  final ValueChanged<bool> onHovered;
  final ValueChanged<bool> onFocused;
  final ValueChanged<String> onOpenLink;

  @override
  State<DeveloperBadge> createState() => DeveloperBadgeState();
}

class DeveloperBadgeState extends State<DeveloperBadge>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _frame = ValueNotifier(0);
  Duration _last = Duration.zero;

  double _angle = 0, _spin = 0;
  double _pull = 0, _pullSpeed = 0;
  late double _turn = _turnTarget;
  double _turnSpeed = 0;
  Offset? _drag;
  bool _hovered = false;
  bool _focused = false;
  bool _reduceMotion = false;

  double get _turnTarget => widget.flipped ? 1 : 0;
  double get _rest => _restTilts[widget.index % _restTilts.length];
  double get _cardTop => 120 + _strapDrops[widget.index % _strapDrops.length];
  BadgeColors get _colors => badgePalette[widget.index % badgePalette.length];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(DeveloperBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.flipped == widget.flipped) return;
    if (_reduceMotion) {
      _turn = _turnTarget;
    } else {
      _spin += widget.flipped ? -0.5 : 0.5;
      _wake();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    super.dispose();
  }

  /// Pushes the badge sideways; positive values swing it to the right.
  void nudge(double amount) {
    if (_reduceMotion || _drag != null) return;
    _spin = (_spin - amount).clamp(-1.1, 1.1);
    _wake();
  }

  void _wake() {
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    const step = 1 / 240;
    for (var t = 0.0; t < dt; t += step) {
      final h = math.min(step, dt - t);
      if (_drag case final drag?) {
        final angle = (-math.atan2(drag.dx, 260)).clamp(-0.45, 0.45);
        final pull = 110 * (1 - math.exp(-math.max(0, drag.dy) / 130));
        _spin += ((angle - _angle) * 260 - _spin * 26) * h;
        _pullSpeed += ((pull - _pull) * 420 - _pullSpeed * 34) * h;
      } else {
        _spin += (-_angle * 46 - _spin * 2.6) * h;
        _pullSpeed += (-_pull * 260 - _pullSpeed * 13) * h;
      }
      _angle += _spin * h;
      _pull += _pullSpeed * h;
      _turnSpeed += ((_turnTarget - _turn) * 130 - _turnSpeed * 17) * h;
      _turn += _turnSpeed * h;
    }
    // Stop the ticker at rest so an idle page costs nothing.
    if (_drag == null &&
        _angle.abs() < 0.001 &&
        _spin.abs() < 0.006 &&
        _pull.abs() < 0.1 &&
        _pullSpeed.abs() < 0.8 &&
        (_turn - _turnTarget).abs() < 0.001 &&
        _turnSpeed.abs() < 0.01) {
      _angle = _spin = _pull = _pullSpeed = _turnSpeed = 0;
      _turn = _turnTarget;
      _ticker.stop();
    }
    _frame.value++;
  }

  void _dragStart(DragStartDetails _) {
    if (_reduceMotion) return;
    _drag = Offset.zero;
    _wake();
  }

  void _dragUpdate(DragUpdateDetails details) {
    if (_drag case final drag?) _drag = drag + details.delta;
  }

  void _dragEnd() {
    _drag = null;
  }

  @override
  Widget build(BuildContext context) {
    final front = RepaintBoundary(
      child: BadgeFront(
        developer: widget.developer,
        index: widget.index,
        colors: _colors,
      ),
    );
    final back = RepaintBoundary(
      child: BadgeBack(
        developer: widget.developer,
        colors: _colors,
        onOpenLink: widget.onOpenLink,
      ),
    );
    return SizedBox(
      height: DeveloperBadge.height,
      child: AnimatedBuilder(
        animation: _frame,
        builder: (context, _) => _hanging(front, back),
      ),
    );
  }

  Widget _hanging(Widget front, Widget back) {
    final showBack = _turn > 0.5;
    final scale = 1 + 0.06 * _turn;
    final flip = Matrix4.identity()
      ..setEntry(3, 2, 0.0014)
      ..rotateY(math.pi * _turn - (showBack ? math.pi : 0))
      ..scaleByDouble(scale, scale, 1, 1);
    final raised = _hovered || _focused || _drag != null || widget.flipped;
    final radius = BorderRadius.circular(16);

    final card = Transform(
      transform: flip,
      alignment: Alignment.topCenter,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: DeveloperBadge.cardSize.width,
        height: DeveloperBadge.cardSize.height,
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: badgeShadow.withValues(alpha: raised ? 0.24 : 0.13),
              blurRadius: raised ? 30 : 16,
              offset: Offset(0, raised ? 16 : 8),
            ),
          ],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(
            color: _focused ? AppTheme.primary : AppTheme.primaryBorder,
            width: _focused ? 2.5 : 1,
          ),
        ),
        child: ClipRRect(borderRadius: radius, child: showBack ? back : front),
      ),
    );

    return Transform.rotate(
      angle: _angle,
      alignment: Alignment.topCenter,
      origin: const Offset(0, DeveloperBadge.railY),
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: LanyardPainter(
                  colors: _colors,
                  railY: DeveloperBadge.railY,
                  cardTop: _cardTop,
                  pull: _pull,
                ),
              ),
            ),
          ),
          Positioned(
            top: _cardTop + _pull,
            child: Transform.rotate(
              angle: _rest * (1 - _turn) + _angle * 0.35,
              alignment: Alignment.topCenter,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.topCenter,
                children: [
                  _interactive(card, showBack),
                  const Positioned(
                    top: -14,
                    child: IgnorePointer(
                      child: CustomPaint(
                        size: Size(54, 38),
                        painter: BadgeClipPainter(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _interactive(Widget card, bool showBack) {
    Widget child = MouseRegion(
      onEnter: (_) => widget.onHovered(true),
      onExit: (_) => widget.onHovered(false),
      onHover: (event) => nudge(event.delta.dx * 0.022),
      child: GestureDetector(onTap: widget.onFlip, child: card),
    );
    child = RawGestureDetector(
      gestures: {
        _PullDownRecognizer:
            GestureRecognizerFactoryWithHandlers<_PullDownRecognizer>(
              _PullDownRecognizer.new,
              (recognizer) => recognizer
                ..supportedDevices = widget.touchPull
                    ? null
                    : const {PointerDeviceKind.mouse, PointerDeviceKind.stylus}
                ..onStart = _dragStart
                ..onUpdate = _dragUpdate
                ..onEnd = ((_) => _dragEnd())
                ..onCancel = _dragEnd,
            ),
      },
      child: child,
    );
    return Semantics(
      container: true,
      button: true,
      label: '${widget.developer.name}, ${widget.developer.role}',
      onTap: widget.onFlip,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onFlip(),
          ),
        },
        onShowHoverHighlight: (value) => setState(() => _hovered = value),
        onShowFocusHighlight: (value) {
          setState(() => _focused = value);
          widget.onFocused(value);
        },
        child: ExcludeSemantics(excluding: !showBack, child: child),
      ),
    );
  }
}

/// Claims only downward drags, so upward swipes still scroll the page.
class _PullDownRecognizer extends VerticalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      globalDistanceMoved > 0 &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
}
