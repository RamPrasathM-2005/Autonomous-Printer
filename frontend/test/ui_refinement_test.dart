import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/models/document.dart';
import 'package:frontend/screens/admin/admin_shell.dart';
import 'package:frontend/screens/print_options_screen.dart';
import 'package:frontend/screens/upload_screen.dart';
import 'package:frontend/services/customer_auth_service.dart';
import 'package:frontend/widgets/auth_dialog.dart';
import 'package:frontend/widgets/ui_feedback.dart';
import 'package:frontend/widgets/ui_state.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'ui_review_capture.dart';

final class SamplePdf extends PlatformFile {
  @override
  final String name;
  SamplePdf([this.name = 'Semester report.pdf']);
  @override
  Future<Uint8List> readAsBytes() async =>
      Uint8List.fromList('%PDF sample'.codeUnits);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final family in ['Manrope', 'Inter', 'Roboto', 'Ahem']) {
      final loader = FontLoader(family);
      loader.addFont(rootBundle.load('assets/fonts/Manrope-Regular.ttf'));
      await loader.load();
    }
    final heading = FontLoader('DM Serif Display')
      ..addFont(rootBundle.load('assets/fonts/DMSerifDisplay-Regular.ttf'));
    await heading.load();
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      final icons = FontLoader('MaterialIcons')
        ..addFont(
          File(
            '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await icons.load();
    }
  });

  testWidgets('Retry restores the department selector after an outage', (
    tester,
  ) async {
    var offline = true;
    await tester.pumpWidget(
      MaterialApp(
        home: UploadScreen(
          loadDepartments: () async => [],
          loadStations: () async {
            if (offline) throw Exception('Offline');
            return [];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    offline = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Select Department'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('Retry only uploads the failed file', (tester) async {
    final attempts = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: UploadScreen(
          pickFiles: () async => [SamplePdf('one.pdf'), SamplePdf('two.pdf')],
          uploadDocument: (bytes, name) async {
            attempts.add(name);
            if (attempts.length == 2) throw Exception('Interrupted');
            return UploadedDocument(
              documentId: name,
              originalFilename: name,
              pages: 1,
              size: bytes.length,
              status: 'ACTIVE',
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final action in [
      'Add document',
      'Choose files',
      'Continue',
      'Continue',
    ]) {
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }
    expect(attempts, ['one.pdf', 'two.pdf', 'two.pdf']);
    expect(find.byType(PrintOptionsScreen), findsOneWidget);
  });

  for (final width in [320.0, 390.0, 1280.0]) {
    testWidgets('Sign-in and signup fields have no leading icons at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final boundary = GlobalKey();
      await http.runWithClient(
        () async {
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.userTheme,
                home: const Scaffold(body: AuthDialog()),
              ),
            ),
          );
          await tester.pumpAndSettle();
          for (final field in tester.widgetList<TextField>(
            find.byType(TextField),
          )) {
            expect(field.decoration?.prefixIcon, isNull);
          }
          expect(find.text('Get OTP').hitTestable(), findsOneWidget);
          await capture(tester, boundary, 'signin-${width.toInt()}');
          await tester.tap(find.text('Sign up'));
          await tester.pumpAndSettle();
          expect(find.text('Full Name'), findsWidgets);
          for (final field in tester.widgetList<TextField>(
            find.byType(TextField),
          )) {
            expect(field.decoration?.prefixIcon, isNull);
          }
          expect(tester.takeException(), isNull);
          await capture(tester, boundary, 'signup-${width.toInt()}');
          await tester.tap(find.text('Sign in'));
          await tester.pumpAndSettle();
          expect(find.text('Full Name'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        },
        () => MockClient(
          (_) async => http.Response(
            jsonEncode([
              {'id': 1, 'name': 'Computer Science', 'code': 'CSE'},
            ]),
            200,
          ),
        ),
      );
    });

    testWidgets('File actions and one pending upload at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pending = Completer<UploadedDocument>();
      var uploads = 0;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.userTheme,
            home: UploadScreen(
              pickFiles: () async => [SamplePdf()],
              uploadDocument: (bytes, name) {
                uploads++;
                return pending.future;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Add document'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await capture(tester, boundary, 'files-${width.toInt()}');
      await tester.tap(find.byTooltip('Remove Semester report.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Semester report.pdf'), findsNothing);
      await tester.tap(find.text('Add document'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Semester report.pdf'), findsNothing);
      await tester.tap(find.text('Add document'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose files'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(uploads, 1);
      expect(find.byType(UiProcessingView), findsOneWidget);
      expect(find.byType(ExcludeFocus), findsWidgets);
      await capture(tester, boundary, 'uploading-${width.toInt()}');
      pending.complete(
        UploadedDocument(
          documentId: 'sample',
          originalFilename: 'Semester report.pdf',
          pages: 1,
          size: 12,
          status: 'UPLOADED',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PrintOptionsScreen), findsOneWidget);
      expect(uploads, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('OTP request disables repeat requests and preserves cooldown', (
    tester,
  ) async {
    final response = Completer<http.Response>();
    var sent = 0;
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.userTheme,
            home: Scaffold(
              body: AuthDialog(
                auth: CustomerAuthService.withClient(http.Client()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byType(TextField).first,
          'sample@nec.edu.in',
        );
        await tester.tap(find.text('Get OTP'));
        await tester.pump();
        expect(sent, 1);
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, 'Get OTP'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester.widget<TextField>(find.byType(TextField).first).enabled,
          isFalse,
        );
        response.complete(http.Response('{}', 200));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.text('30s'), findsOneWidget);
        expect(
          tester.widget<TextField>(find.byType(TextField).first).enabled,
          isTrue,
        );
        expect(sent, 1);
        await tester.pumpWidget(const SizedBox());
      },
      () => MockClient((request) async {
        if (request.method == 'POST') {
          sent++;
          return response.future;
        }
        return http.Response('[]', 200);
      }),
    );
  });

  testWidgets('Processing blocks background input and clamps percentage', (
    tester,
  ) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.userTheme,
        home: Scaffold(
          body: UiProcessingOverlay(
            isProcessing: true,
            title: 'Processing payment',
            progress: 1.5,
            child: TextButton(
              onPressed: () => pressed++,
              child: const Text('Pay'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('100%'), findsOneWidget);
    expect(
      tester.widget<ExcludeFocus>(find.byType(ExcludeFocus).last).excluding,
      isTrue,
    );
    await tester.tap(find.text('Pay'), warnIfMissed: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(pressed, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Reduced motion stops loading animations', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: const Scaffold(
            body: Column(children: [UiSpinner(), UiSkeleton(width: 100)]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CircularProgressIndicator>(
            find.byType(CircularProgressIndicator),
          )
          .value,
      isNotNull,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('Admin account menu and narrow drawer navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: MaterialApp(
          theme: AppTheme.adminTheme,
          debugShowCheckedModeBanner: false,
          routes: {
            '/admin/departments': (_) =>
                const Scaffold(body: Text('Department destination')),
          },
          home: const AdminShell(
            currentSection: AdminNavSection.dashboard,
            title: 'Dashboard',
            body: AdminContentSkeleton(showMetrics: true),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 16));
    await capture(tester, boundary, 'admin-loading-390');
    await tester.tap(find.byTooltip('Administrator account'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('User App'), findsOneWidget);
    expect(find.text('Sign out'), findsOneWidget);
    expect(find.text('Online'), findsNothing);
    await tester.tapAt(const Offset(20, 300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Departments'));
    await tester.pumpAndSettle();
    expect(find.text('Department destination'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
