import 'package:flutter/material.dart';

import '../config/api_config.dart';
import '../config/messages.dart';
import '../config/theme.dart';
import '../models/print_server.dart';
import '../services/api_service.dart';

/// Status of one station as students see it. A station is ready only when it
/// is online and at least one of its printers can take a job.
({String label, String? detail, bool ready}) stationStatus(PrintServer s) {
  final status = s.status.toUpperCase();
  if (status == 'MAINTENANCE' || status == 'DISABLED') {
    return (
      label: AppMessages.maintenance,
      detail: AppMessages.stationMaintenance,
      ready: false,
    );
  }
  if (!s.isOnline) {
    return (
      label: AppMessages.offline,
      detail: AppMessages.stationOffline,
      ready: false,
    );
  }
  if (s.printers.isEmpty) {
    return (
      label: AppMessages.noPrinter,
      detail: AppMessages.stationNoPrinter,
      ready: false,
    );
  }
  if (!s.canAcceptJobs) {
    return (
      label: AppMessages.printerNotReady,
      detail: AppMessages.stationPrinterNotReady,
      ready: false,
    );
  }
  return (label: AppMessages.ready, detail: null, ready: true);
}

/// Printer types a station offers right now, e.g. "B&W, Colour".
String readyPrinterTypes(PrintServer s) {
  final ready = s.printers.where((p) => p.isAvailable);
  final types = <String>[
    if (ready.any((p) => !p.supportsColor)) 'B&W',
    if (ready.any((p) => p.supportsColor)) 'Colour',
  ];
  return types.join(', ');
}

/// Front page department dropdown showing which print stations are ready.
class StationStatusBar extends StatefulWidget {
  const StationStatusBar({super.key, this.loadDepartments, this.loadStations});

  final Future<List<Map<String, dynamic>>> Function()? loadDepartments;
  final Future<List<PrintServer>> Function()? loadStations;

  @override
  State<StationStatusBar> createState() => _StationStatusBarState();
}

class _StationStatusBarState extends State<StationStatusBar> {
  final ApiService _api = ApiService();
  List<Map<String, dynamic>> _departments = [];
  List<PrintServer> _stations = [];
  int? _departmentId;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final results = await Future.wait<Object>([
        widget.loadDepartments?.call() ?? _api.fetchDepartments(),
        widget.loadStations?.call() ?? _api.fetchPrintServers(),
      ]);
      if (!mounted) return;
      setState(() {
        _departments = results[0] as List<Map<String, dynamic>>;
        _stations = results[1] as List<PrintServer>;
        _loading = false;
        final preferred = _stations
            .where((s) => s.id == ApiConfig.selectedStationId)
            .firstOrNull;
        _departmentId ??=
            ApiConfig.selectedDepartmentId ?? preferred?.departmentId;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  int? _idOf(Map<String, dynamic> d) =>
      d['id'] is int ? d['id'] as int : int.tryParse('${d['id']}');

  String _labelOf(Map<String, dynamic> d) {
    final code = '${d['code'] ?? ''}'.trim();
    final name = '${d['name'] ?? ''}'.trim();
    return [code, name].where((v) => v.isNotEmpty).join(' - ');
  }

  List<PrintServer> _stationsFor(int? departmentId) => departmentId == null
      ? _stations
      : _stations.where((s) => s.departmentId == departmentId).toList();

  String _summary(List<PrintServer> stations) => AppMessages.readyCount(
    stations.where((s) => stationStatus(s).ready).length,
    stations.length,
  );

  /// Department subtitle: how many stations are ready, or why none is.
  String _departmentDetail(List<PrintServer> stations) {
    if (stations.isEmpty) return AppMessages.noStations;
    final ready = stations.where((s) => stationStatus(s).ready).length;
    if (ready > 0) return _summary(stations);
    final online = stations.where((s) => s.isOnline).toList();
    return stationStatus(online.isNotEmpty ? online.first : stations.first)
            .detail ??
        AppMessages.offline;
  }

  Future<void> _select(int id) async {
    setState(() => _departmentId = id < 0 ? null : id);
    await ApiConfig.updateSelectedDepartmentId(_departmentId);
    final ready = _stationsFor(_departmentId)
        .where((s) => stationStatus(s).ready)
        .firstOrNull;
    if (ready != null && ready.id != ApiConfig.selectedStationId) {
      await ApiConfig.updateSelectedStationId(ready.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            const Icon(
              Icons.apartment_rounded,
              size: 16,
              color: AppTheme.danger,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                AppMessages.stationsFailed,
                style: const TextStyle(fontSize: 12, color: AppTheme.danger),
              ),
            ),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    final selected = _departments
        .where((d) => _idOf(d) == _departmentId)
        .firstOrNull;
    final shown = _stationsFor(_departmentId);
    final title = selected == null
        ? AppMessages.allDepartments
        : _labelOf(selected);
    final readyCount = shown.where((s) => stationStatus(s).ready).length;
    final String text;
    if (_loading) {
      text = AppMessages.loadingDepartments;
    } else {
      text = '$title ${AppMessages.onlineCount(readyCount)}';
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          Flexible(
            child: PopupMenuButton<int>(
              tooltip: AppMessages.selectDepartment,
              enabled: !_loading,
              onSelected: _select,
              itemBuilder: (_) => [
                const PopupMenuItem<int>(
                  value: -1,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.apartment_rounded,
                      color: AppTheme.primary,
                    ),
                    title: Text(AppMessages.allDepartmentsCampus),
                    subtitle: Text(AppMessages.allDepartmentsDetail),
                  ),
                ),
                ..._departments.where((d) => _idOf(d) != null).map((d) {
                  final stations = _stationsFor(_idOf(d));
                  final ready = stations
                      .where((s) => stationStatus(s).ready)
                      .length;
                  return PopupMenuItem<int>(
                    value: _idOf(d)!,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.school_outlined,
                        color: AppTheme.primary,
                      ),
                      title: Text(_labelOf(d)),
                      subtitle: Text(_departmentDetail(stations)),
                      trailing: ready > 0
                          ? Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: Colors.green.shade300,
                                ),
                              ),
                              child: Text(
                                '$ready ${AppMessages.ready.toLowerCase()}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.green.shade800,
                                ),
                              ),
                            )
                          : null,
                    ),
                  );
                }),
              ],
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.apartment_rounded,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const Icon(
                      Icons.expand_more,
                      size: 16,
                      color: AppTheme.primary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
