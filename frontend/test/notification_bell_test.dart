import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:frontend/models/order_notice.dart';
import 'package:frontend/models/user_profile.dart';
import 'package:frontend/services/session_store.dart';
import 'package:frontend/widgets/notification_bell.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SessionStore.init();
  });

  final notices = [
    OrderNotice(
      id: 'o2:COMPLETED',
      orderId: 'o2',
      kind: 'PRINT_COMPLETE',
      title: 'Print complete',
      document: 'lab.pdf',
      at: DateTime.utc(2026, 12, 3, 10),
    ),
    OrderNotice(
      id: 'o1:PAID',
      orderId: 'o1',
      kind: 'PAYMENT_CONFIRMED',
      title: 'Payment confirmed',
      document: 'notes.pdf',
      code: '482913',
      at: DateTime.utc(2026, 12, 3, 9),
    ),
  ];

  Future<void> pumpBell(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              NotificationBell(
                user: UserProfile(id: 7, role: 'USER'),
                loadNotices: () async => notices,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('Bell shows unread count and compact notices', (tester) async {
    await pumpBell(tester);
    expect(find.text('2'), findsOneWidget);

    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('Payment confirmed'), findsOneWidget);
    expect(find.text('Code 482913 · notes.pdf'), findsOneWidget);
    expect(find.text('Print complete'), findsOneWidget);
    expect(find.text('lab.pdf'), findsOneWidget);
    // Opening the list marks everything as seen.
    expect(find.text('2'), findsNothing);
  });

  testWidgets('Seen notices stay read after a reload', (tester) async {
    await SessionStore.write(
      'order-notices-seen:7',
      DateTime.utc(2026, 12, 3, 10).toIso8601String(),
    );
    await pumpBell(tester);
    expect(find.byType(Badge), findsOneWidget);
    expect(find.text('1'), findsNothing);
    expect(find.text('2'), findsNothing);
  });

  testWidgets('Cancelled order shows the refund state', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              NotificationBell(
                user: UserProfile(id: 8, role: 'USER'),
                loadNotices: () async => [
                  OrderNotice(
                    id: 'o3:CANCELLED',
                    orderId: 'o3',
                    kind: 'ORDER_CANCELLED',
                    title: 'Order cancelled',
                    document: 'draft.pdf',
                    note: 'Refund Rs. 4.00 completed',
                    at: DateTime.utc(2026, 12, 3, 11),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('Notifications'));
    await tester.pumpAndSettle();
    expect(find.text('Order cancelled'), findsOneWidget);
    expect(find.text('Refund Rs. 4.00 completed · draft.pdf'), findsOneWidget);
    expect(find.byIcon(Icons.cancel_outlined), findsOneWidget);
  });
}
