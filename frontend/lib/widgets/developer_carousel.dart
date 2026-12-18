import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../models/developer_profile.dart';
import 'developer_badge.dart';
import 'developer_badge_faces.dart';

/// Developer badges hanging from a circular rail that keeps turning until the
/// pointer comes near. Opening a badge brings it to the front.
class DeveloperCarousel extends StatefulWidget {
  const DeveloperCarousel({
    super.key,
    required this.developers,
    required this.initialIndex,
    required this.open,
    required this.scale,
    required this.touchPull,
    required this.onFlip,
    required this.onOpenLink,
  });

  /// Stage height before [scale] is applied.
  static const stageHeight = 544.0;

  final List<DeveloperProfile> developers;

  /// Badge shown at the front when the page opens.
  final int initialIndex;
  final int? open;
  final double scale;
  final bool touchPull;
  final ValueChanged<int> onFlip;
  final ValueChanged<String> onOpenLink;

  @override
  State<DeveloperCarousel> createState() => _DeveloperCarouselState();
}

class _DeveloperCarouselState extends State<DeveloperCarousel>
    with SingleTickerProviderStateMixin {
  /// Radians per second; one turn takes about half a minute.
  static const _cruise = -0.22;

  late final Ticker _ticker = createTicker(_tick);
  late final _badges = [
    for (final _ in widget.developers) GlobalKey<DeveloperBadgeState>(),
  ];
  late final _phase = ValueNotifier(-widget.initialIndex * _slot);

  /// Seconds the first badge stays in front before the ring starts turning.
  double _hold = 2;
  Duration _last = Duration.zero;
  double _speed = 0;
  double _radius = 300;
  bool _near = false;
  bool _dragging = false;
  int? _focused;
  bool _reduceMotion = false;

  double get _slot => 2 * math.pi / widget.developers.length;
  int? get _target => widget.open ?? _focused;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _wake();
  }

  @override
  void didUpdateWidget(DeveloperCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open != widget.open) _wake();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _phase.dispose();
    super.dispose();
  }

  void _wake() {
    if (_reduceMotion) {
      _ticker.stop();
      _speed = 0;
      if (_target case final target?) _phase.value += _distanceTo(target);
      return;
    }
    if (_ticker.isActive) return;
    _last = Duration.zero;
    _ticker.start();
  }

  /// Shortest turn that brings [index] to the front.
  double _distanceTo(int index) {
    final angle = index * _slot + _phase.value;
    return -math.atan2(math.sin(angle), math.cos(angle));
  }

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = elapsed;
    if (_dragging) return;
    final before = _speed;
    final target = _target;
    if (target != null) {
      const step = 1 / 240;
      for (var t = 0.0; t < dt; t += step) {
        final h = math.min(step, dt - t);
        _speed += (_distanceTo(target) * 34 - _speed * 11) * h;
        _phase.value += _speed * h;
      }
      if (_distanceTo(target).abs() < 0.0005 && _speed.abs() < 0.002) {
        _phase.value += _distanceTo(target);
        _rest();
      }
    } else {
      _hold = math.max(0, _hold - dt);
      final wanted = _near || _hold > 0 ? 0.0 : _cruise;
      _speed += (wanted - _speed) * (1 - math.exp(-dt * (_near ? 5 : 1.8)));
      _phase.value += _speed * dt;
      if (_near && _speed.abs() < 0.002) _rest();
    }
    _swing(_speed - before);
  }

  // An idle ring stops ticking until something moves it again.
  void _rest() {
    _speed = 0;
    _ticker.stop();
  }

  // Badges lag behind whenever the ring speeds up or slows down.
  void _swing(double change) {
    if (change.abs() < 0.0015) return;
    for (var i = 0; i < _badges.length; i++) {
      final facing = math.cos(i * _slot + _phase.value);
      _badges[i].currentState?.nudge(-change * facing * _radius * 0.0035);
    }
  }

  void _setNear(bool near) {
    if (_near == near) return;
    _near = near;
    _wake();
  }

  void _setFocused(int index, bool focused) {
    if (focused) {
      _focused = index;
    } else if (_focused == index) {
      _focused = null;
    }
    _wake();
  }

  void _dragUpdate(DragUpdateDetails details) {
    _phase.value += details.delta.dx / (_radius * widget.scale);
    for (final badge in _badges) {
      badge.currentState?.nudge(-details.delta.dx * 0.01);
    }
  }

  void _dragEnd([double velocity = 0]) {
    if (!_dragging) return;
    _dragging = false;
    _speed = (velocity / (_radius * widget.scale)).clamp(-4.0, 4.0);
    _wake();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth / widget.scale;
      _radius = (width / 2 - 130).clamp(300.0, 600.0);
      return MouseRegion(
        // Movement, not mere presence, pauses the ring: the pointer may
        // already be resting here when the page opens.
        onHover: (_) => _setNear(true),
        onExit: (_) => _setNear(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => _dragging = true,
          onHorizontalDragUpdate: _dragUpdate,
          onHorizontalDragEnd: (details) =>
              _dragEnd(details.primaryVelocity ?? 0),
          onHorizontalDragCancel: _dragEnd,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Flow(
              clipBehavior: Clip.none,
              delegate: _RingDelegate(
                phase: _phase,
                count: widget.developers.length,
                radius: _radius,
                scale: widget.scale,
              ),
              children: [
                for (var i = 0; i < widget.developers.length; i++)
                  FocusTraversalOrder(
                    order: NumericFocusOrder(i.toDouble()),
                    child: DeveloperBadge(
                      key: _badges[i],
                      developer: widget.developers[i],
                      index: i,
                      flipped: widget.open == i,
                      touchPull: widget.touchPull,
                      onFlip: () => widget.onFlip(i),
                      onFocused: (focused) => _setFocused(i, focused),
                      onOpenLink: widget.onOpenLink,
                    ),
                  ),
                for (final front in [false, true])
                  IgnorePointer(
                    child: CustomPaint(
                      painter: RingRailPainter(
                        radius: _radius,
                        rise: _RingDelegate.rise,
                        centerY: _RingDelegate.centerY,
                        scale: widget.scale,
                        front: front,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Places badges around the ring and paints them from back to front.
class _RingDelegate extends FlowDelegate {
  _RingDelegate({
    required this.phase,
    required this.count,
    required this.radius,
    required this.scale,
  }) : super(repaint: phase);

  /// Half the ring's height on screen, as if seen from slightly above.
  static const rise = 36.0;
  static const centerY = 22 + rise;

  final ValueNotifier<double> phase;
  final int count;
  final double radius;
  final double scale;

  @override
  Size getSize(BoxConstraints constraints) =>
      Size(constraints.maxWidth, DeveloperCarousel.stageHeight * scale);

  @override
  BoxConstraints getConstraintsForChild(int i, BoxConstraints constraints) =>
      i < count
      ? BoxConstraints.tight(
          const Size(DeveloperBadge.width, DeveloperBadge.height),
        )
      : BoxConstraints.tight(getSize(constraints));

  @override
  void paintChildren(FlowPaintingContext context) {
    final angles = [
      for (var i = 0; i < count; i++) i * 2 * math.pi / count + phase.value,
    ];
    final order = [for (var i = 0; i < count; i++) i]
      ..sort((a, b) => math.cos(angles[a]).compareTo(math.cos(angles[b])));

    context.paintChild(count);
    var frontRailPainted = false;
    for (final i in order) {
      final depth = math.cos(angles[i]);
      if (depth >= 0 && !frontRailPainted) {
        context.paintChild(count + 1);
        frontRailPainted = true;
      }
      _paintBadge(context, i, math.sin(angles[i]), depth);
    }
  }

  void _paintBadge(
    FlowPaintingContext context,
    int i,
    double side,
    double depth,
  ) {
    final size = scale * (0.78 + 0.22 * depth);
    final turn = Matrix4.identity()
      ..setEntry(3, 2, 0.0011)
      ..rotateY(-0.42 * side);
    final transform =
        Matrix4.translationValues(
            context.size.width / 2 + side * radius * scale,
            (centerY + rise * depth) * scale,
            0,
          )
          ..multiply(turn)
          ..scaleByDouble(size, size, 1, 1)
          ..translateByDouble(
            -DeveloperBadge.width / 2,
            -DeveloperBadge.railY,
            0,
            1,
          );
    // Badges fade into the page as they pass behind.
    final opacity = depth >= 0.2 ? 1.0 : 0.5 + 0.5 * (depth + 1) / 1.2;
    context.paintChild(i, transform: transform, opacity: opacity);
  }

  @override
  bool shouldRelayout(_RingDelegate oldDelegate) => oldDelegate.scale != scale;

  @override
  bool shouldRepaint(_RingDelegate oldDelegate) =>
      oldDelegate.radius != radius ||
      oldDelegate.scale != scale ||
      oldDelegate.phase != phase;
}
