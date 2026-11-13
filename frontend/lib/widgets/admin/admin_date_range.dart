import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../config/theme.dart';
import 'admin_primitives.dart';

class AdminDateRangePicker extends StatefulWidget {
  final DateTime firstDate;
  final DateTime lastDate;
  final DateTimeRange initialRange;
  const AdminDateRangePicker({
    super.key,
    required this.firstDate,
    required this.lastDate,
    required this.initialRange,
  });
  @override
  State<AdminDateRangePicker> createState() => _AdminDateRangePickerState();
}

class _AdminDateRangePickerState extends State<AdminDateRangePicker> {
  late DateTime _start = DateUtils.dateOnly(widget.initialRange.start);
  late DateTime _end = DateUtils.dateOnly(widget.initialRange.end);
  bool _editingEnd = false;

  void _chooseStart(DateTime value) => setState(() {
    _start = value;
    if (_end.isBefore(value)) _end = value;
    _editingEnd = true;
  });

  Widget _calendar(bool end) => CalendarDatePicker(
    key: ValueKey('${end ? 'end' : 'start'}-${end ? _end : _start}'),
    initialDate: end ? _end : _start,
    firstDate: end ? _start : widget.firstDate,
    lastDate: widget.lastDate,
    onDateChanged: end ? (value) => setState(() => _end = value) : _chooseStart,
  );

  Widget _date(bool end) => Expanded(
    child: OutlinedButton(
      onPressed: () => setState(() => _editingEnd = end),
      style: OutlinedButton.styleFrom(
        backgroundColor: _editingEnd == end
            ? AppTheme.primarySurface
            : Colors.white,
        side: BorderSide(
          color: _editingEnd == end ? AppTheme.primary : AppTheme.adminBorder,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            end ? 'To' : 'From',
            style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 4),
          Text(
            DateFormat('d MMM yyyy').format(end ? _end : _start),
            style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => AdminDialog(
    title: const Text('Date range'),
    content: SizedBox(
      width: 680,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [_date(false), const SizedBox(width: 12), _date(true)]),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) => constraints.maxWidth >= 600
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _calendar(false)),
                      const SizedBox(width: 16),
                      Expanded(child: _calendar(true)),
                    ],
                  )
                : _calendar(_editingEnd),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(context, DateTimeRange(start: _start, end: _end)),
        child: const Text('Apply'),
      ),
    ],
  );
}
