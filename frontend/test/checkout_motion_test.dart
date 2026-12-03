import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/widgets/checkout_motion.dart';

import 'ui_review_capture.dart';

Widget host(Widget child, {double width = 340}) => MaterialApp(
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, child: child),
    ),
  ),
);

void main() {
  setUpAll(() async {
    final sdk = Platform.environment['UI_REVIEW_FLUTTER_ROOT'];
    if (sdk != null) {
      await (FontLoader('MaterialIcons')..addFont(
            File(
              '$sdk/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
            ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
          ))
          .load();
    }
    for (final family in ['Roboto', 'Ahem']) {
      await (FontLoader(
        family,
      )..addFont(rootBundle.load('assets/fonts/Manrope-Regular.ttf'))).load();
    }
  });
  testWidgets(
    'Partial drag and taps do not submit; full drag submits only once',
    (tester) async {
      var calls = 0;
      final pending = Completer<void>();
      await tester.pumpWidget(
        host(
          SlideToPay(
            onConfirm: () {
              calls++;
              return pending.future;
            },
          ),
        ),
      );
      final handle = find.byKey(const ValueKey('pay-slide-handle'));
      await tester.tap(handle);
      await tester.drag(handle, const Offset(90, 0));
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.drag(handle, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(calls, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(calls, 1);
      pending.complete();
      await tester.pumpAndSettle();
      await tester.drag(handle, const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(calls, 2);
    },
  );

  testWidgets('Commit keeps far edge fixed and cancellation never pays', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        SlideToPay(
          onConfirm: () async {
            calls++;
          },
        ),
      ),
    );
    final handle = find.byKey(const ValueKey('pay-slide-handle'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await gesture.moveBy(const Offset(130, 0));
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(calls, 0);
    await tester.drag(handle, const Offset(310, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final before = tester.getRect(handle);
    await tester.pump(const Duration(milliseconds: 100));
    final during = tester.getRect(handle);
    expect((before.right - during.right).abs(), lessThan(4));
    expect(during.width, greaterThan(before.width));
    expect(calls, 0);
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('A drag made of many small moves reaches the end and submits', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        SlideToPay(
          onConfirm: () async {
            calls++;
          },
        ),
      ),
    );
    final handle = find.byKey(const ValueKey('pay-slide-handle'));
    final gesture = await tester.startGesture(tester.getCenter(handle));
    for (var i = 0; i < 40; i++) {
      await gesture.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('Keyboard activation works and disabled control cannot submit', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        SlideToPay(
          onConfirm: () async {
            calls++;
          },
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.pumpWidget(
      host(
        SlideToPay(
          enabled: false,
          onConfirm: () async {
            calls++;
          },
        ),
      ),
    );
    await tester.drag(
      find.byKey(const ValueKey('pay-slide-handle')),
      const Offset(300, 0),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(calls, 1);
  });

  testWidgets('Checkout overlay blocks actions and restores them when idle', (
    tester,
  ) async {
    var calls = 0;
    Widget page(bool busy) => host(
      CheckoutOverlay(
        busy: busy,
        label: 'Verifying payment',
        child: SizedBox(
          height: 500,
          child: Center(
            child: TextButton(
              onPressed: () {
                calls++;
              },
              child: const Text('Underlying action'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Underlying action'), warnIfMissed: false);
    expect(calls, 0);
    expect(find.text('Verifying payment'), findsOneWidget);
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Underlying action'));
    expect(calls, 1);
  });

  for (final width in [320.0, 1100.0]) {
    testWidgets('Checkout preview and reduced motion at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      Widget page(bool busy) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: Size(width, 740), disableAnimations: true),
          child: RepaintBoundary(
            key: key,
            child: Scaffold(
              backgroundColor: const Color(0xFFECF2FA),
              body: CheckoutOverlay(
                busy: busy,
                label: 'Preparing checkout',
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: SizedBox(
                      width: 420,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'Print order',
                            style: TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 20),
                          const Text('Total  INR 24.00'),
                          const SizedBox(height: 24),
                          SlideToPay(onConfirm: () async {}),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(false));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'checkout-slide-${width.toInt()}');
      await tester.pumpWidget(page(true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'checkout-overlay-${width.toInt()}');
    });
  }
}
