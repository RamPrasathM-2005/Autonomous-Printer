import 'package:flutter/material.dart';

import '../config/theme.dart';

class UiSpinner extends StatelessWidget {
  final double size;
  final Color? color;
  final String label;

  const UiSpinner({
    super.key,
    this.size = 20,
    this.color,
    this.label = 'Loading',
  });

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(
      value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
      strokeWidth: 2,
      strokeCap: StrokeCap.round,
      color: color ?? AppTheme.primary,
      semanticsLabel: label,
    ),
  );
}

/// A neutral placeholder; it never implies a fabricated completion percentage.
class UiSkeleton extends StatefulWidget {
  final double? width;
  final double height;
  const UiSkeleton({super.key, this.width, this.height = 14});

  @override
  State<UiSkeleton> createState() => _UiSkeletonState();
}

class _UiSkeletonState extends State<UiSkeleton>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _controller.stop();
      _controller.value = 0.5;
    } else {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: Color.lerp(
            const Color(0xFFE9EEF6),
            const Color(0xFFF3F6FA),
            _controller.value,
          ),
          borderRadius: BorderRadius.circular(5),
        ),
      ),
    ),
  );
}

class AdminContentSkeleton extends StatelessWidget {
  final bool showMetrics;
  const AdminContentSkeleton({super.key, this.showMetrics = false});

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Loading content',
    liveRegion: true,
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: LayoutBuilder(
        builder: (context, constraints) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (showMetrics) ...[
              Wrap(
                spacing: 16,
                runSpacing: 16,
                children: List.generate(
                  constraints.maxWidth < 520 ? 2 : 4,
                  (_) => Container(
                    width: constraints.maxWidth < 520
                        ? (constraints.maxWidth - 16) / 2
                        : (constraints.maxWidth - 48) / 4,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border.all(color: AppTheme.border),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        UiSkeleton(width: 70, height: 12),
                        SizedBox(height: 18),
                        UiSkeleton(width: 50, height: 25),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: AppTheme.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const UiSkeleton(width: 140, height: 18),
                  const SizedBox(height: 28),
                  for (var i = 0; i < 5; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          const UiSkeleton(width: 32, height: 32),
                          const SizedBox(width: 14),
                          const Expanded(child: UiSkeleton()),
                          const SizedBox(width: 24),
                          if (constraints.maxWidth > 520) ...[
                            const Expanded(child: UiSkeleton(height: 12)),
                            const SizedBox(width: 24),
                          ],
                          const UiSkeleton(width: 52, height: 22),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class UiSegmentedTabs<T> extends StatelessWidget {
  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;

  const UiSegmentedTabs({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(4),
    decoration: BoxDecoration(
      color: AppTheme.surfaceSubtle,
      borderRadius: BorderRadius.circular(10),
    ),
    child: Row(
      children: options.entries.map((entry) {
        final selected = entry.key == value;
        return Expanded(
          child: Semantics(
            selected: selected,
            child: TextButton(
              onPressed: onChanged == null ? null : () => onChanged!(entry.key),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                backgroundColor: selected ? Colors.white : Colors.transparent,
                foregroundColor: selected
                    ? AppTheme.primaryDark
                    : AppTheme.textSecondary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(7),
                  side: BorderSide(
                    color: selected ? AppTheme.border : Colors.transparent,
                  ),
                ),
              ),
              child: Text(entry.value),
            ),
          ),
        );
      }).toList(),
    ),
  );
}
