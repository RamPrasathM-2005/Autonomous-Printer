import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frontend/config/theme.dart';
import 'package:frontend/models/developer_profile.dart';
import 'package:frontend/screens/about_screen.dart';
import 'package:frontend/widgets/help_action.dart';

void main() {
  testWidgets('Developer portraits alternate sides on wide screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.userTheme, home: const AboutScreen()),
    );
    await tester.pumpAndSettle();
    final portraits = find.byType(Image);
    expect(
      tester.getCenter(portraits.at(0)).dx,
      lessThan(tester.getCenter(find.text(achupporiDevelopers[0].name)).dx),
    );
    expect(
      tester.getCenter(portraits.at(1)).dx,
      greaterThan(tester.getCenter(find.text(achupporiDevelopers[1].name)).dx),
    );
    expect(find.text('GitHub'), findsNWidgets(9));
    expect(find.text('Email'), findsNWidgets(9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Help opens About and returns to the FAQs', (tester) async {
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
      await tester.scrollUntilVisible(
        find.text(achupporiDevelopers.last.name),
        400,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text(achupporiDevelopers.last.name), findsOneWidget);
    });
  }
}
