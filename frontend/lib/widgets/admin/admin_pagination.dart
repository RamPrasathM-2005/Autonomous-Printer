import 'package:flutter/material.dart';

import '../../config/theme.dart';

class AdminPagination extends StatelessWidget {
  final String summary;
  final int page;
  final int pages;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  const AdminPagination({
    super.key,
    required this.summary,
    required this.page,
    required this.pages,
    this.onPrevious,
    this.onNext,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    decoration: const BoxDecoration(
      color: Color(0xFFF8FAFC),
      border: Border(top: BorderSide(color: AppTheme.adminBorder)),
    ),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final controls = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Page $page of ${pages < 1 ? 1 : pages}',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(width: 12),
            IconButton.filledTonal(
              tooltip: 'Previous page',
              onPressed: onPrevious,
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                side: const BorderSide(color: AppTheme.adminBorder),
              ),
              icon: const Icon(Icons.chevron_left, size: 18),
            ),
            const SizedBox(width: 6),
            IconButton.filledTonal(
              tooltip: 'Next page',
              onPressed: onNext,
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                side: const BorderSide(color: AppTheme.adminBorder),
              ),
              icon: const Icon(Icons.chevron_right, size: 18),
            ),
          ],
        );
        final caption = Text(
          summary,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        );
        if (constraints.maxWidth < 600) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              caption,
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight, child: controls),
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: caption),
            controls,
          ],
        );
      },
    ),
  );
}
