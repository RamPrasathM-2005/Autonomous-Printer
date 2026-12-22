import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'config/api_config.dart';
import 'config/theme.dart';
import 'screens/upload_screen.dart';
import 'screens/admin_login_screen.dart';
import 'screens/admin/admin_dashboard_screen.dart';
import 'screens/admin/departments_screen.dart';
import 'screens/admin/reports_screen.dart';
import 'screens/admin/reconciliation_screen.dart';
import 'screens/admin/printers_screen.dart';
import 'screens/admin/users_screen.dart';
import 'screens/admin/settings_screen.dart';

import 'services/customer_auth_service.dart';
import 'services/admin_auth_service.dart';
import 'screens/admin/admin_session_guard.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await ApiConfig.init();
    await CustomerAuthService().init();
    runApp(const PrintApp());
  } catch (_) {
    runApp(
      MaterialApp(
        theme: AppTheme.userTheme,
        home: Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Unable to open secure storage.'),
                const SizedBox(height: 12),
                FilledButton(onPressed: main, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class PrintApp extends StatelessWidget {
  const PrintApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Achuppori',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.userTheme,
      // A direct admin URL should not also start UploadScreen and the login
      // screen underneath it. Those routes issue their own requests on startup.
      onGenerateInitialRoutes: (name) => [_route(RouteSettings(name: name))],
      onGenerateRoute: _route,
    );
  }

  Route<dynamic> _route(RouteSettings settings) {
    final path = Uri.tryParse(settings.name ?? '/')?.path
        .replaceAll(RegExp(r'/+$'), '');
    final page = kIsWeb
        ? switch (path) {
            '/admin' || '/admin/login' => const AdminLoginScreen(),
            '/admin/dashboard' => const AdminDashboardScreen(),
            '/admin/departments' => const DepartmentsScreen(),
            '/admin/reports' => _reportsPage(settings.arguments),
            '/admin/printers' => const PrintersScreen(),
            '/admin/users' => const UsersScreen(),
            '/admin/settings' => const SettingsScreen(),
            '/admin/reconciliation' => const ReconciliationScreen(),
            _ => null,
          }
        : null;
    final needsLogin =
        page != null && page is! AdminLoginScreen && AdminAuthService.expired;
    return MaterialPageRoute(
      settings: needsLogin
          ? const RouteSettings(name: '/admin/login')
          : settings,
      builder: (_) => page == null
          ? const UploadScreen()
          : Theme(
              data: AppTheme.adminTheme,
              child: needsLogin || page is AdminLoginScreen
                  ? const AdminLoginScreen()
                  : AdminSessionGuard(child: page),
            ),
    );
  }

  Widget _reportsPage(Object? args) {
    final map = args is Map ? args : const {};
    return ReportsScreen(
      initialDepartmentId: args is int ? args : map['department_id'] as int?,
      initialPrinterId: args is String ? args : map['printer_id'] as String?,
      initialUserId: map['user_id'] as int?,
    );
  }
}
