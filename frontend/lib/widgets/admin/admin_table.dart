import 'package:flutter/material.dart';

import '../../config/theme.dart';

/// A bounded viewport keeps wide tables scrollable without moving the page.
class AdminTable extends StatefulWidget {
  final DataTable table;
  final bool compactRows;
  const AdminTable({super.key, required this.table, this.compactRows = false});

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

  Widget _compactRow(DataRow row) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: row.cells.first.child),
            row.cells.last.child,
          ],
        ),
        for (var i = 1; i < row.cells.length - 1; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.textSecondary,
                    ),
                    child: widget.table.columns[i].label,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: row.cells[i].child,
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final source = widget.table;
      if (widget.compactRows && constraints.maxWidth < 720) {
        return Column(
          children: [
            for (final row in source.rows) ...[
              _compactRow(row),
              const Divider(height: 1),
            ],
          ],
        );
      }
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
                        cell.child,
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
