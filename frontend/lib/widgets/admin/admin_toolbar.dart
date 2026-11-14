import 'package:flutter/material.dart';

import '../../config/theme.dart';

class AdminFilter {
  final Widget child;
  final double width;
  final bool grow;
  const AdminFilter({required this.child, this.width = 200, this.grow = false});
}

/// Search/actions stay visible; secondary filters collapse on small screens.
class AdminToolbar extends StatelessWidget {
  final List<AdminFilter> fields;
  final List<Widget> actions;
  final int activeFilterCount;
  const AdminToolbar({
    super.key,
    required this.fields,
    this.actions = const [],
    this.activeFilterCount = 0,
  });

  Widget _fields(List<AdminFilter> values, double width) {
    final stacked = width < 600;
    final used =
        values.fold<double>(0, (total, field) => total + field.width) +
        (values.length - 1) * 12;
    final growers = values.where((field) => field.grow).length;
    return Wrap(
      spacing: 12,
      runSpacing: 14,
      crossAxisAlignment: WrapCrossAlignment.end,
      children: [
        for (final field in values)
          SizedBox(
            width: stacked
                ? width
                : (field.width +
                          (field.grow && used < width && growers > 0
                              ? (width - used) / growers
                              : 0))
                      .clamp(0, width),
            child: field.child,
          ),
      ],
    );
  }

  Widget _actions() => Wrap(
    spacing: 8,
    runSpacing: 8,
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: actions,
  );
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      if (fields.isEmpty) return _actions();
      if (width < 600) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            fields.first.child,
            if (actions.isNotEmpty) ...[const SizedBox(height: 12), _actions()],
            if (fields.length > 1) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                key: const ValueKey('admin-secondary-filters'),
                maintainState: true,
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 12),
                shape: const Border(),
                collapsedShape: const Border(),
                leading: const Icon(
                  Icons.filter_list,
                  size: 18,
                  color: AppTheme.primaryDark,
                ),
                title: Text(
                  activeFilterCount > 0
                      ? 'Filters ($activeFilterCount)'
                      : 'Filters',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                children: [_fields(fields.skip(1).toList(), width)],
              ),
            ],
          ],
        );
      }
      if (actions.isNotEmpty && fields.first.grow && width >= 900) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: fields.first.child),
                const SizedBox(width: 24),
                _actions(),
              ],
            ),
            if (fields.length > 1) ...[
              const SizedBox(height: 16),
              _fields(fields.skip(1).toList(), width),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          _fields(fields, width),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 12),
            Align(alignment: Alignment.centerRight, child: _actions()),
          ],
        ],
      );
    },
  );
}

EdgeInsets adminPageInsets(BuildContext context) =>
    EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24);
