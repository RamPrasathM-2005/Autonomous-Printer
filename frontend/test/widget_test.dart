import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/main.dart';
import 'package:frontend/screens/admin_login_screen.dart';
import 'package:frontend/screens/upload_screen.dart';

void main() {
  testWidgets('Customer theme stays separate from administration', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const PrintApp());
    expect(find.byType(PrintApp), findsOneWidget);
    if (!kIsWeb) {
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(
        app.routes!.keys.where((path) => path.startsWith('/admin')),
        isEmpty,
      );
      for (final route in [
        '/admin',
        '/admin/login',
        '/admin/dashboard',
        '/admin/users',
        '/admin/settings',
        '/admin/reports',
        '/admin/reconciliation',
        '/admin/printers',
        '/admin/departments',
      ]) {
        final page = app.onGenerateRoute!(RouteSettings(name: route));
        expect(page, isA<MaterialPageRoute>());
        final context = tester.element(find.byType(UploadScreen));
        expect((page as MaterialPageRoute).builder(context), isA<UploadScreen>());
      }
    }
    final userContext = tester.element(find.byType(UploadScreen));
    expect(
      Theme.of(userContext).textTheme.bodyMedium?.fontFamily,
      AppTheme.userFont,
    );
    expect(
      Theme.of(userContext).textTheme.headlineSmall?.fontFamily,
      AppTheme.headingFont,
    );
    expect(Theme.of(userContext).scaffoldBackgroundColor, AppTheme.userCanvas);
    Navigator.of(userContext).pushNamed('/admin/login');
    await tester.pumpAndSettle();
    if (!kIsWeb) {
      expect(find.byType(AdminLoginScreen), findsNothing);
      expect(find.byType(UploadScreen), findsOneWidget);
      return;
    }
    final adminContext = tester.element(find.byType(AdminLoginScreen));
    expect(Theme.of(adminContext).textTheme.bodyMedium?.fontFamily, 'Manrope');
    expect(
      Theme.of(adminContext).textTheme.headlineSmall?.fontFamily,
      isNot(AppTheme.headingFont),
    );
    expect(
      Theme.of(adminContext).scaffoldBackgroundColor,
      AppTheme.adminCanvas,
    );
    Navigator.of(adminContext).pop();
    await tester.pumpAndSettle();
    expect(
      Theme.of(tester.element(find.byType(UploadScreen)))
          .textTheme
          .bodyMedium
          ?.fontFamily,
      AppTheme.userFont,
    );
    expect(
      Theme.of(tester.element(find.byType(UploadScreen)))
          .textTheme
          .headlineSmall
          ?.fontFamily,
      AppTheme.headingFont,
    );
  });
}
