import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/screens/admin/reconciliation_screen.dart';
import 'package:frontend/services/session_store.dart';

import 'ui_review_capture.dart';

Map<String, dynamic> report({String? status = 'SUCCESS'}) => {
  'month': '2026-12',
  'summary': {
    'collected': 1250.0,
    'refunded': 12.0,
    'fees': 29.5,
    'bank_verified': 980.5,
    'settled': 154.0,
    'awaiting': 74.0,
    'open_issues': 1,
  },
  'sync': {
    'status': status,
    'succeeded_at': '2026-12-14T04:30:00+00:00',
    'error': null,
  },
  'transaction_count': 1,
  'issues': [
    {
      'key': 'PAYMENT_NOT_CONFIRMED:pay_A1',
      'code': 'PAYMENT_NOT_CONFIRMED',
      'label': 'Paid at Razorpay, order not confirmed',
      'reference': 'pay_A1b2C3d4E5f6G7',
      'order_id': 'ORD-20261210-0042',
      'amount': 12.0,
      'at': '2026-12-10T05:00:00+00:00',
      'review_note': null,
    },
    {
      'key': 'BANK_AMOUNT:setl_B2',
      'code': 'BANK_AMOUNT',
      'label': 'Bank credit differs from settlement',
      'reference': 'setl_B2c3D4e5F6g7H8',
      'order_id': null,
      'amount': -4.0,
      'at': '2026-12-08T05:00:00+00:00',
      'review_note': 'Corrected by the bank',
    },
  ],
  'settlements': [
    for (final (id, verified) in [
      ('setl_A1b2C3d4E5f6G7', true),
      ('setl_B2c3D4e5F6g7H8', false),
    ])
      {
        'id': id,
        'status': 'processed',
        'utr': 'AXISCN0987654321',
        'at': '2026-12-09T05:00:00+00:00',
        'amount': 250980.5,
        'printing_net': 980.5,
        'bank_verified': verified,
        'bank_source': verified ? 'STATEMENT' : null,
        'bank_amount': verified ? 250980.5 : null,
        'bank_credited_on': verified ? '2026-12-09' : null,
        'bank_reference': verified ? 'NEFT AXISCN0987654321 RAZORPAY' : null,
        'checked_by': verified ? 'Accounts Admin' : null,
      },
  ],
};

void main() {
  setUpAll(() async {
    for (final family in ['Manrope', 'Inter', 'Roboto', 'Ahem', 'monospace']) {
      final loader = FontLoader(family);
      loader.addFont(
        File('assets/fonts/Manrope-Regular.ttf')
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
      await loader.load();
    }
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      final icons = FontLoader('MaterialIcons');
      icons.addFont(
        File(
          '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
      await icons.load();
    }
  });
  setUp(() => SessionStore.write('admin_access_token', 'audit-token'));
  tearDown(() => SessionStore.clear('admin_access_token'));

  Future<void> open(
    WidgetTester tester,
    double width,
    Future<void> Function(List<http.Request> requests, GlobalKey key) body, {
    http.Response? Function(http.Request request)? respond,
    bool settle = true,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <http.Request>[];
    final key = GlobalKey();
    await http.runWithClient(
      () async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: AppTheme.adminTheme,
              home: const ReconciliationScreen(),
            ),
          ),
        );
        settle
            ? await tester.pumpAndSettle()
            : await tester.pump(const Duration(milliseconds: 100));
        await body(requests, key);
      },
      () => MockClient((request) async {
        requests.add(request);
        final custom = respond?.call(request);
        if (custom != null) return custom;
        if (request.url.path.endsWith('/transactions')) {
          return http.Response(
            jsonEncode({
              'total': 60,
              'items': [
                {
                  'kind': 'payment',
                  'reference': 'pay_A1b2C3d4E5f6G7',
                  'order_id': 'ORD-20261209-0007',
                  'amount': 12.0,
                  'fee': 0.28,
                  'net': 11.72,
                  'at': '2026-12-09T05:00:00+00:00',
                  'settlement_id': 'setl_A1b2C3d4E5f6G7',
                  'utr': 'AXISCN0987654321',
                  'state': 'BANK_VERIFIED',
                },
              ],
            }),
            200,
          );
        }
        if (request.method == 'GET') {
          return http.Response(jsonEncode(report()), 200);
        }
        return http.Response('', 204);
      }),
    );
  }

  for (final width in [1440.0, 800.0, 390.0]) {
    testWidgets('Reconciliation at $width', (tester) async {
      await open(tester, width, (requests, key) async {
        expect(find.text('₹1,250.00'), findsOneWidget);
        expect(find.text('Differences (1)'), findsOneWidget);
        expect(
          find.text('Paid at Razorpay, order not confirmed'),
          findsOneWidget,
        );
        expect(find.text('Reviewed'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'reconciliation-${width.toInt()}');

        await tester.tap(find.text('Settlements'));
        await tester.pumpAndSettle();
        expect(find.text('Verified 9 Dec'), findsOneWidget);
        expect(find.text('Not checked'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'settlements-${width.toInt()}');

        await tester.tap(find.text('Transactions'));
        await tester.pumpAndSettle();
        expect(find.text('₹11.72'), findsOneWidget);
        final next = find.byTooltip('Next page');
        await tester.ensureVisible(next);
        await tester.tap(next);
        await tester.pumpAndSettle();
        expect(
          requests.any((r) => r.url.queryParameters['offset'] == '25'),
          isTrue,
        );
        expect(tester.takeException(), isNull);
        await capture(tester, key, 'transactions-${width.toInt()}');
      });
    });
  }

  testWidgets('Entering a bank credit and reviewing a difference', (
    tester,
  ) async {
    await open(tester, 1440, (requests, key) async {
      await tester.tap(find.text('Review'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the resolution'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Refunded manually');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final review = requests.singleWhere((r) => r.method == 'POST');
      expect(jsonDecode(review.body), {
        'key': 'PAYMENT_NOT_CONFIRMED:pay_A1',
        'note': 'Refunded manually',
      });

      await tester.tap(find.text('Settlements'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Settlement actions').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter bank credit'));
      await tester.pumpAndSettle();
      await capture(tester, key, 'bank-credit-dialog');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final credit = requests.singleWhere((r) => r.method == 'PUT');
      expect(
        credit.url.path,
        endsWith('/settlements/setl_B2c3D4e5F6g7H8/bank'),
      );
      expect(jsonDecode(credit.body), {
        'credited_on': '2026-12-09',
        'reference': 'AXISCN0987654321',
      });
      expect(find.text('Bank credit'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('A running sync refreshes by itself and stops when done', (
    tester,
  ) async {
    var syncing = true;
    await open(
      tester,
      1440,
      (requests, _) async {
        expect(find.text('Syncing with Razorpay'), findsOneWidget);
        syncing = false;
        await tester.pump(const Duration(seconds: 4));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.text('Syncing with Razorpay'), findsNothing);
        final count = requests.length;
        await tester.pump(const Duration(seconds: 10));
        expect(requests.length, count);
      },
      respond: (request) => request.url.path.endsWith('/reconciliation')
          ? http.Response(
              jsonEncode(report(status: syncing ? 'RUNNING' : 'SUCCESS')),
              200,
            )
          : null,
      settle: false,
    );
  });

  testWidgets('Incomplete responses show Retry without a partial report', (tester) async {
    await open(tester, 1440, (requests, _) async {
      expect(find.text('Retry'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, respond: (_) => http.Response('{}', 200));
  });

  testWidgets('A failed load can be retried', (tester) async {
    var fail = true;
    await open(tester, 1440, (requests, _) async {
      expect(find.text('Retry'), findsOneWidget);
      fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('₹1,250.00'), findsOneWidget);
    }, respond: (request) => fail ? http.Response('down', 503) : null);
  });
}
