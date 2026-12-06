import 'api_service.dart';

/// Readable station names for customer screens; falls back to the ID.
class StationNames {
  static final Map<String, String> _names = {};
  static Future<void>? _loading;

  static String of(String id) => _names[id] ?? id;

  static Future<void> load() {
    if (_names.isNotEmpty) return Future.value();
    return _loading ??= ApiService()
        .fetchPrintServers()
        .then((servers) {
          for (final s in servers) {
            _names[s.id] = s.location.isEmpty
                ? s.name
                : '${s.name}, ${s.location}';
          }
        })
        .catchError((_) {})
        .whenComplete(() => _loading = null);
  }
}
