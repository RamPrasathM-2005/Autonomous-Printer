import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/session_store.dart';

const String kBackendUrl = String.fromEnvironment(
  'BACKEND_URL',
  defaultValue: 'https://nec.edu.in/achuppori',
);

// Release name injected by scripts/package_deployment.py. Appended to static
// download URLs so every release gets a new CDN cache key.
const String kAppRelease = String.fromEnvironment('APP_RELEASE');

class ApiConfig {
  static String get apkDownloadUrl => kAppRelease.isEmpty
      ? '$baseUrl/downloads/achuppori.apk'
      : '$baseUrl/downloads/achuppori.apk?v=${Uri.encodeQueryComponent(kAppRelease)}';

  static String normalizeBackendUrl(String url) {
    var cleaned = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleaned.endsWith('/api')) {
      cleaned = cleaned.substring(0, cleaned.length - 4);
    }
    return cleaned;
  }

  static String get defaultBackendUrl {
    if (kIsWeb) {
      final origin = Uri.base.origin;
      final path = Uri.base.path;
      if (path.startsWith('/achuppori')) {
        return normalizeBackendUrl('$origin/achuppori');
      }
      return normalizeBackendUrl(origin);
    }
    if (kBackendUrl.isNotEmpty) return normalizeBackendUrl(kBackendUrl);
    return 'https://nec.edu.in/achuppori';
  }

  static const String allowedStudentDomain = 'nec.edu.in';
  static const String adminHelpdeskEmail = 'achupporihelpdesk@gmail.com';

  static bool isAllowedEmail(String email) {
    final clean = email.trim().toLowerCase();
    if (clean.isEmpty) return false;
    if (clean == adminHelpdeskEmail) return true;
    return clean.endsWith('@$allowedStudentDomain');
  }

  static String backendUrl = defaultBackendUrl;
  static String get baseUrl => backendUrl;
  // Only the physical kiosk uses a loopback hardware connection.
  static const String agentUrl = 'http://127.0.0.1:5001';
  static String? selectedStationId;
  // Department chosen on the front page; null means all departments.
  static int? selectedDepartmentId;

  static Uri runtimeConfigUri(String backendUrl) =>
      Uri.parse('${normalizeBackendUrl(backendUrl)}/env.json');

  static Future<void> init() async {
    backendUrl = defaultBackendUrl;
    final uri = Uri.tryParse(backendUrl);
    if (!kIsWeb &&
        kReleaseMode &&
        (uri == null ||
            uri.scheme != 'https' ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            uri.hasQuery ||
            uri.hasFragment)) {
      throw StateError('Release API requires HTTPS.');
    }
    if (uri != null &&
        uri.host != 'localhost' &&
        uri.host != '127.0.0.1' &&
        !uri.host.endsWith('.local') &&
        !uri.host.endsWith('.test')) {
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          uri.hasQuery ||
          uri.hasFragment) {
        throw StateError('Production backend URL must use HTTPS.');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await SessionStore.init(prefs);

    if (SessionStore.read('production_origin') != backendUrl) {
      for (final key in [
        'student_auth_access_token',
        'student_auth_refresh_token',
        'student_auth_user_profile',
      ]) {
        await SessionStore.clear(key);
      }
      await SessionStore.write('production_origin', backendUrl);
    }
    for (final key in [
      'backend_base_url',
      'backend_override_origin',
      'agent_base_url',
    ]) {
      await prefs.remove(key);
    }
    if (SessionStore.read('admin_origin') != null &&
        SessionStore.read('admin_origin') != backendUrl) {
      for (final key in [
        'admin_access_token',
        'admin_refresh_token',
        'admin_origin',
      ]) {
        await SessionStore.clear(key);
      }
    }
    final stationLink = kIsWeb ? Uri.base.queryParameters['station'] : null;
    selectedStationId = stationLink ?? prefs.getString('selected_station_id');
    // A station link decides the department; otherwise keep the last choice.
    selectedDepartmentId = stationLink == null
        ? prefs.getInt('selected_department_id')
        : null;
  }

  static Future<void> updateSelectedDepartmentId(int? departmentId) async {
    selectedDepartmentId = departmentId;
    final prefs = await SharedPreferences.getInstance();
    if (departmentId == null) {
      await prefs.remove('selected_department_id');
    } else {
      await prefs.setInt('selected_department_id', departmentId);
    }
  }

  static Future<void> updateSelectedStationId(String stationId) async {
    selectedStationId = stationId;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('selected_station_id', stationId);
  }
}
