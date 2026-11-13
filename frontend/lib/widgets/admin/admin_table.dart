import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// A bounded viewport keeps wide tables scrollable without moving the page.
class AdminTable extends StatefulWidget {
  final DataTable table;
  const AdminTable({super.key, required this.table});

  @override
  State<AdminTable> createState() => _AdminTableState();
}

class _AdminTableState extends State<AdminTable> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _cell(Widget child) {
    if (child is! Text && child is! Column) return child;
    String label(Widget value) => switch (value) {
      Text() => value.data ?? value.textSpan?.toPlainText() ?? '',
      Column() =>
        value.children.map(label).where((s) => s.isNotEmpty).join('\n'),
      _ => '',
    };
    return Tooltip(
      message: label(child),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 180),
        child: DefaultTextStyle.merge(
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final source = widget.table;
      final table = DataTable(
        key: source.key,
        columns: source.columns,
        rows: source.rows
            .map(
              (row) => DataRow(
                key: row.key,
                selected: row.selected,
                onSelectChanged: row.onSelectChanged,
                onLongPress: row.onLongPress,
                color:
                    row.color ??
                    WidgetStateProperty.resolveWith(
                      (states) => states.contains(WidgetState.hovered)
                          ? AppTheme.primary.withValues(alpha: .035)
                          : null,
                    ),
                mouseCursor: row.mouseCursor,
                cells: row.cells
                    .map(
                      (cell) => DataCell(
                        _cell(cell.child),
                        placeholder: cell.placeholder,
                        showEditIcon: cell.showEditIcon,
                        onTap: cell.onTap,
                        onDoubleTap: cell.onDoubleTap,
                        onLongPress: cell.onLongPress,
                        onTapDown: cell.onTapDown,
                        onTapCancel: cell.onTapCancel,
                      ),
                    )
                    .toList(),
              ),
            )
            .toList(),
        decoration: source.decoration,
        border: source.border,
        clipBehavior: source.clipBehavior,
        dataRowColor: source.dataRowColor,
        sortColumnIndex: source.sortColumnIndex,
        sortAscending: source.sortAscending,
        onSelectAll: source.onSelectAll,
        showCheckboxColumn: source.showCheckboxColumn,
        showBottomBorder: source.showBottomBorder,
        checkboxHorizontalMargin: source.checkboxHorizontalMargin,
        horizontalMargin: 16,
        columnSpacing: 20,
        headingRowHeight: 44,
        dataRowMinHeight: 60,
        dataRowMaxHeight: 68,
        headingRowColor: const WidgetStatePropertyAll(
          AppTheme.adminTableHeader,
        ),
        headingTextStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: AppTheme.textSecondary,
        ),
        dataTextStyle: Theme.of(context).textTheme.bodySmall
            ?.copyWith(fontSize: 13, color: AppTheme.textPrimary),
        dividerThickness: .7,
      );
      if (!constraints.hasBoundedWidth) return table;
      return ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          trackVisibility: true,
          notificationPredicate: (notification) => notification.depth == 0,
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(bottom: 10),
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: table,
            ),
          ),
        ),
      );
    },
  );
}

class AdminTableAction {
  final String label;
  final IconData icon;
  final VoidCallback onSelected;
  final bool destructive;
  const AdminTableAction(
    this.label,
    this.icon,
    this.onSelected, {
    this.destructive = false,
  });
}

class AdminRowActions extends StatelessWidget {
  final String label;
  final List<AdminTableAction> actions;
  const AdminRowActions({
    super.key,
    required this.label,
    required this.actions,
  });

  @override
  Widget build(BuildContext context) => PopupMenuButton<int>(
    tooltip: label,
    position: PopupMenuPosition.under,
    constraints: const BoxConstraints(minWidth: 200, maxWidth: 300),
    icon: const Icon(Icons.more_horiz, size: 20),
    onSelected: (index) => actions[index].onSelected(),
    itemBuilder: (context) => [
      for (var index = 0; index < actions.length; index++) ...[
        if (index > 0 &&
            actions[index].destructive &&
            !actions[index - 1].destructive)
          const PopupMenuDivider(),
        PopupMenuItem(
          value: index,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                actions[index].icon,
                size: 17,
                color: actions[index].destructive
                    ? AppTheme.danger
                    : AppTheme.textSecondary,
              ),
              const SizedBox(width: 10),
              Text(
                actions[index].label,
                style: TextStyle(
                  color: actions[index].destructive
                      ? AppTheme.danger
                      : AppTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ],
    ],
  );
}
