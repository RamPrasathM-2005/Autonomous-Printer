import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// A compact, text-first metric. Colors/icons are retained as optional API
/// parameters so callers keep their existing data and action contracts.
class StatCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  final Color iconColor;
  final Color? iconBgColor;
  final String? subtitle;
  final Widget? badge;
  final VoidCallback? onTap;
  const StatCard({
    super.key,
    required this.title,
    required this.value,
    required this.icon,
    required this.iconColor,
    this.iconBgColor,
    this.subtitle,
    this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 28,
                      height: 1.15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.5,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                ),
                ?badge,
              ],
            ),
            if (subtitle != null && subtitle!.isNotEmpty) ...[
              const SizedBox(height: 5),
              Text(
                subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  height: 1.35,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// A flat summary band keeps counts together without separate card frames.
class AdminMetrics extends StatelessWidget {
  final List<Widget> children;
  const AdminMetrics({super.key, required this.children});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth < 260
          ? 1
          : constraints.maxWidth < 760
          ? 2
          : 4;
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: AppTheme.adminBorder)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (
              var row = 0;
              row < (children.length / columns).ceil();
              row++
            ) ...[
              if (row > 0) const SizedBox(height: 12),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var col = 0; col < columns; col++)
                      Expanded(
                        child: row * columns + col < children.length
                            ? DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border(
                                    left: col > 0
                                        ? const BorderSide(
                                            color: AppTheme.adminBorder,
                                          )
                                        : BorderSide.none,
                                  ),
                                ),
                                child: children[row * columns + col],
                              )
                            : const SizedBox(),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}
