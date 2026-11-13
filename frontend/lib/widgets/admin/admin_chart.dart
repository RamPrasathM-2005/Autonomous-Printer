import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../config/theme.dart';

class AdminChartPoint {
  final String label;
  final num value;
  const AdminChartPoint(this.label, this.value);
}

class AdminBarChart extends StatelessWidget {
  final String title;
  final String unit;
  final List<AdminChartPoint> points;
  const AdminBarChart({
    super.key,
    required this.title,
    required this.unit,
    required this.points,
  });

  @override
  Widget build(BuildContext context) {
    final maximum = points.fold<double>(
      1,
      (current, point) => math.max(current, point.value.toDouble()),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 24),
            if (points.isEmpty)
              const SizedBox(
                height: 180,
                child: Center(
                  child: Text(
                    'No records for this period',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) => SizedBox(
                  height: 204,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 40,
                        height: 176,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final fraction in [1.0, .5, 0.0])
                              Text(
                                (maximum * fraction).ceil().toString(),
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: math
                                .max(
                                  0,
                                  math.max(
                                    constraints.maxWidth - 40,
                                    points.length * 52,
                                  ),
                                )
                                .toDouble(),
                            height: 204,
                            child: Stack(
                              children: [
                                for (final top in [0.0, 88.0, 176.0])
                                  Positioned(
                                    left: 0,
                                    right: 0,
                                    top: top,
                                    child: const Divider(
                                      height: 1,
                                      color: AppTheme.adminBorder,
                                    ),
                                  ),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    for (final point in points)
                                      Expanded(
                                        child: Semantics(
                                          label:
                                              '${point.label}: ${point.value} $unit',
                                          child: Tooltip(
                                            message:
                                                '${point.label}: ${point.value} $unit',
                                            triggerMode: TooltipTriggerMode.tap,
                                            child: Column(
                                              mainAxisAlignment:
                                                  MainAxisAlignment.end,
                                              children: [
                                                SizedBox(
                                                  height: 176,
                                                  child: Align(
                                                    alignment:
                                                        Alignment.bottomCenter,
                                                    child: Container(
                                                      width: 24,
                                                      height:
                                                          176 *
                                                          (point.value /
                                                                  maximum)
                                                              .clamp(0, 1),
                                                      decoration: const BoxDecoration(
                                                        color: AppTheme.primary,
                                                        borderRadius:
                                                            BorderRadius.vertical(
                                                              top:
                                                                  Radius.circular(
                                                                    4,
                                                                  ),
                                                            ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 10),
                                                Text(
                                                  point.label,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11,
                                                    color:
                                                        AppTheme.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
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
    );
  }
}
