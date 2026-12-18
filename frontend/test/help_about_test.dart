import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/models/developer_profile.dart';
import 'package:frontend/screens/about_screen.dart';
import 'package:frontend/widgets/developer_badge.dart';
import 'package:frontend/widgets/help_action.dart';

void main() {
  void reduceMotion(WidgetTester tester) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  Future<void> openAbout(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.userTheme, home: const AboutScreen()),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }

  Finder nameOf(int i) => find.text(achupporiDevelopers[i].name);

  Future<void> run(WidgetTester tester, int frames) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  testWidgets('The ring turns until the pointer comes near', (tester) async {
    await openAbout(tester, const Size(1500, 900));
    expect(
      tester.getCenter(find.text('Hari Muthu Ganesh')).dx,
      closeTo(750, 12),
    );
    final start = tester.getCenter(nameOf(0)).dx;
    await run(tester, 240);
    expect((tester.getCenter(nameOf(0)).dx - start).abs(), greaterThan(30));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(750, 300));
    await mouse.moveTo(const Offset(752, 300));
    await tester.pumpAndSettle();
    final stopped = tester.getCenter(nameOf(0)).dx;
    await run(tester, 60);
    expect(tester.getCenter(nameOf(0)).dx, stopped);

    await mouse.moveTo(const Offset(10, 10));
    await run(tester, 90);
    expect((tester.getCenter(nameOf(0)).dx - stopped).abs(), greaterThan(30));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Opening a badge brings it to the front and holds the ring', (
    tester,
  ) async {
    await openAbout(tester, const Size(1500, 900));
    await tester.tap(nameOf(1));
    await tester.pumpAndSettle();
    expect(find.text(achupporiDevelopers[1].summary), findsOneWidget);
    expect(
      tester.getCenter(find.byType(DeveloperBadge).at(1)).dx,
      closeTo(750, 2),
    );
  });

  testWidgets('One badge flips at a time and Escape turns it back', (
    tester,
  ) async {
    reduceMotion(tester);
    await openAbout(tester, const Size(1500, 900));
    expect(find.byType(DeveloperBadge), findsNWidgets(10));
    expect(find.text('GitHub'), findsNothing);

    await tester.tap(nameOf(1));
    await tester.pumpAndSettle();
    expect(find.text(achupporiDevelopers[1].summary), findsOneWidget);
    await tester.tap(nameOf(2));
    await tester.pumpAndSettle();
    expect(find.text(achupporiDevelopers[1].summary), findsNothing);
    expect(find.text(achupporiDevelopers[2].summary), findsOneWidget);
    await tester.tap(nameOf(2));
    await tester.pumpAndSettle();
    expect(find.text('GitHub'), findsNothing);
    await tester.tap(nameOf(3));
    await tester.pumpAndSettle();
    expect(find.text('GitHub'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('GitHub'), findsNothing);

    Focus.of(tester.element(nameOf(0))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(achupporiDevelopers[0].summary), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(achupporiDevelopers[0].summary), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Every badge lists Email and GitHub', (tester) async {
    reduceMotion(tester);
    await openAbout(tester, const Size(1500, 900));
    // Start at the front badge so each next one is in view.
    for (var n = 0; n < achupporiDevelopers.length; n++) {
      final i = (n + 3) % achupporiDevelopers.length;
      await tester.tap(nameOf(i));
      await tester.pumpAndSettle();
      for (final (label, value) in [
        ('Email', achupporiDevelopers[i].email),
        ('GitHub', achupporiDevelopers[i].githubUrl),
      ]) {
        final button = tester.widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        );
        expect(button.enabled, value != null);
      }
    }
    expect(tester.takeException(), isNull);
  });

  for (final (size, kind) in const [
    (Size(1500, 900), PointerDeviceKind.mouse),
    (Size(390, 844), PointerDeviceKind.touch),
  ]) {
    testWidgets('A badge pulled by ${kind.name} springs back unflipped', (
      tester,
    ) async {
      await openAbout(tester, size);
      final rest = tester.getCenter(nameOf(3));
      final gesture = await tester.startGesture(rest, kind: kind);
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 14));
        await tester.pump(const Duration(milliseconds: 32));
      }
      expect(tester.getCenter(nameOf(3)).dy, greaterThan(rest.dy + 30));
      await gesture.up();
      await run(tester, 300);
      expect(tester.getCenter(nameOf(3)).dy, closeTo(rest.dy, 60));
      expect(find.text('GitHub'), findsNothing);
    });
  }

  testWidgets('Help opens About and returns to the FAQs', (tester) async {
    reduceMotion(tester);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.userTheme, home: const HelpScreen()),
    );
    await tester.scrollUntilVisible(find.text('About Achuppori'), 250);
    await tester.tap(find.text('About Achuppori'));
    await tester.pumpAndSettle();
    expect(find.byType(AboutScreen), findsOneWidget);
    expect(find.text('Meet the developers'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(achupporiDevelopers.length));
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Payment not confirmed'), -200);
    await tester.tap(find.text('Payment not confirmed'));
    await tester.pumpAndSettle();
    expect(
      find.text('Use Check payment status on your order before paying again.'),
      findsOneWidget,
    );
  });

  for (final width in [320.0, 390.0, 768.0, 1280.0]) {
    testWidgets('About fits width $width with enlarged text', (tester) async {
      reduceMotion(tester);
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.userTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!,
          ),
          home: const AboutScreen(),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(achupporiDevelopers.last.name));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(achupporiDevelopers.last.name), findsOneWidget);
    });
  }
}
