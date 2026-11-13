import 'package:flutter/material.dart';

import '../../config/theme.dart';

class AdminFilter {
  final Widget child;
  final double width;
  final bool grow;
  const AdminFilter({required this.child, this.width = 200, this.grow = false});
}

/// Fields share a baseline on desktop and use the available width on mobile.
class AdminToolbar extends StatelessWidget {
  final List<AdminFilter> fields;
  final List<Widget> actions;
  const AdminToolbar({
    super.key,
    required this.fields,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final stacked = constraints.maxWidth < 600;
      final fixedWidth = fields.fold<double>(
        0,
        (sum, field) => sum + field.width,
      );
      final extra =
          constraints.maxWidth - fixedWidth - (fields.length - 1) * 12;
      final growing = fields.where((field) => field.grow).length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 16,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              for (final field in fields)
                SizedBox(
                  width: stacked
                      ? constraints.maxWidth
                      : (field.width +
                                (field.grow && extra > 0 ? extra / growing : 0))
                            .clamp(0, constraints.maxWidth),
                  child: field.child,
                ),
            ],
          ),
          if (actions.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Divider(height: 1, color: AppTheme.adminBorder),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: actions,
            ),
          ],
        ],
      );
    },
  );
}

EdgeInsets adminPageInsets(BuildContext context) =>
    EdgeInsets.all(MediaQuery.sizeOf(context).width < 600 ? 16 : 24);
