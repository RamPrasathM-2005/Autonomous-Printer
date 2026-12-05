import 'package:flutter/material.dart';

import '../config/messages.dart';
import '../config/theme.dart';
import '../models/print_server.dart';

/// One department as the customer sees it before paying.
///
/// [station] is the station the order is sent to, or null when no printer in
/// the department can take the order. [problem] then says why.
class DepartmentOption {
  const DepartmentOption({
    required this.key,
    required this.label,
    required this.stationIds,
    this.station,
    this.problem,
    this.status = 'Ready',
  });

  final String key;
  final String label;
  final Set<String> stationIds;
  final PrintServer? station;
  final String? problem;
  final String status;

  bool get ready => station != null;
}

/// Mirrors the server rule: colour orders use colour printers, black and white
/// orders use black and white printers, and double-sided needs duplex.
bool printerMatches(Printer p, {required bool colour, required bool duplex}) =>
    p.isAvailable && p.supportsColor == colour && (!duplex || p.supportsDuplex);

List<DepartmentOption> buildDepartmentOptions({
  required List<Map<String, dynamic>> departments,
  required List<PrintServer> stations,
  required bool colour,
  required bool duplex,
  String? preferredStationId,
}) {
  final groups = <String, (String, List<PrintServer>)>{};
  final known = <int>{};
  for (final d in departments) {
    final id = d['id'] is int ? d['id'] as int : int.tryParse('${d['id']}');
    if (id == null) continue;
    known.add(id);
    final members = stations.where((s) => s.departmentId == id).toList();
    if (members.isEmpty) continue;
    final code = '${d['code'] ?? ''}'.trim();
    final name = '${d['name'] ?? ''}'.trim();
    final label = [code, name].where((v) => v.isNotEmpty).join(' - ');
    groups['d$id'] = (label.isEmpty ? 'Department $id' : label, members);
  }
  final other = stations
      .where((s) => s.departmentId == null || !known.contains(s.departmentId))
      .toList();
  if (other.isNotEmpty) groups['other'] = ('Other locations', other);

  return groups.entries.map((entry) {
    final (label, members) = entry.value;
    int matching(PrintServer s) => s.isOnline
        ? s.printers
              .where((p) => printerMatches(p, colour: colour, duplex: duplex))
              .length
        : 0;
    final candidates = members.where((s) => matching(s) > 0).toList()
      ..sort((a, b) {
        if (a.id == preferredStationId) return -1;
        if (b.id == preferredStationId) return 1;
        return matching(b).compareTo(matching(a));
      });
    final ids = members.map((s) => s.id).toSet();
    if (candidates.isNotEmpty) {
      return DepartmentOption(
        key: entry.key,
        label: label,
        stationIds: ids,
        station: candidates.first,
      );
    }
    final online = members.any((s) => s.canAcceptJobs);
    // A printer of this type is installed, whatever its current state.
    final hasKind = members.any(
      (s) => s.printers.any((p) => p.supportsColor == colour),
    );
    final kindReady = members.any(
      (s) =>
          s.isOnline &&
          s.printers.any(
            (p) => printerMatches(p, colour: colour, duplex: false),
          ),
    );
    final (status, problem) = !hasKind
        ? (
            colour ? AppMessages.noColour : AppMessages.noBw,
            colour ? AppMessages.noColourPrinter : AppMessages.noBwPrinter,
          )
        : !online
        ? (AppMessages.offline, AppMessages.departmentOffline)
        : !kindReady
        ? (
            AppMessages.printerNotReady,
            colour ? AppMessages.colourNotReady : AppMessages.bwNotReady,
          )
        : (AppMessages.noDoubleSided, AppMessages.noDuplex(colour));
    return DepartmentOption(
      key: entry.key,
      label: label,
      stationIds: ids,
      problem: problem,
      status: status,
    );
  }).toList();
}

class DepartmentPicker extends StatelessWidget {
  const DepartmentPicker({
    super.key,
    required this.options,
    required this.selectedKey,
    required this.onChanged,
    this.loading = false,
    this.loadFailed = false,
    this.onRetry,
  });

  final List<DepartmentOption> options;
  final String? selectedKey;

  /// Null locks the choice (an order already exists).
  final ValueChanged<String>? onChanged;
  final bool loading;
  final bool loadFailed;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final selected = options.where((o) => o.key == selectedKey).firstOrNull;
    final Widget field;
    if (loading) {
      field = _frame(
        child: const Row(
          children: [
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            SizedBox(width: 10),
            Flexible(
              child: Text(
                'Loading departments',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: AppTheme.textMuted),
              ),
            ),
          ],
        ),
      );
    } else if (loadFailed || options.isEmpty) {
      field = _frame(
        child: Row(
          children: [
            Expanded(
              child: Text(
                loadFailed
                    ? 'Could not load departments.'
                    : 'No printers are available right now.',
                style: const TextStyle(fontSize: 13, color: AppTheme.danger),
              ),
            ),
            if (onRetry != null)
              TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      );
    } else {
      field = _frame(
        child: DropdownButtonHideUnderline(
          child: DropdownButton<String>(
            value: selected?.key,
            isExpanded: true,
            borderRadius: BorderRadius.circular(8),
            icon: Icon(
              onChanged == null
                  ? Icons.lock_outline_rounded
                  : Icons.unfold_more_rounded,
              size: 18,
              color: AppTheme.textMuted,
            ),
            hint: const Text(
              'Select department',
              style: TextStyle(fontSize: 14, color: AppTheme.textMuted),
            ),
            onChanged: onChanged == null
                ? null
                : (key) {
                    if (key != null) onChanged!(key);
                  },
            selectedItemBuilder: (_) => options
                .map(
                  (o) => Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      o.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                  ),
                )
                .toList(),
            items: options
                .map(
                  (o) => DropdownMenuItem<String>(
                    value: o.key,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            o.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: o.ready
                                  ? AppTheme.textPrimary
                                  : AppTheme.textMuted,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          o.status,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: o.ready
                                ? AppTheme.success
                                : AppTheme.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Department',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        field,
        if (selected?.problem != null) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: AppTheme.danger,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  selected!.problem!,
                  style: const TextStyle(fontSize: 12, color: AppTheme.danger),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _frame({required Widget child}) => Container(
    constraints: const BoxConstraints(minHeight: 46),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    alignment: Alignment.centerLeft,
    decoration: BoxDecoration(
      color: onChanged == null && !loading
          ? AppTheme.surfaceLight
          : AppTheme.surfaceSubtle,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppTheme.border),
    ),
    child: child,
  );
}
