import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['UI_REVIEW_FLUTTER_ROOT'] == null) return;
  // Asset decoding uses real asynchronous work in widget tests. Wait for local
  // images before capturing, then paint the decoded frame (including the logo).
  final assets = tester
      .widgetList<Image>(find.byType(Image))
      .map((widget) => widget.image)
      .whereType<AssetImage>()
      .toList();
  await tester.runAsync(() async {
    for (final asset in assets) {
      await precacheImage(asset, key.currentContext!);
    }
  });
  await tester.pump(const Duration(milliseconds: 16));
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject() as RenderRepaintBoundary)
            .toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final output = File(
      '${Platform.environment['UI_REVIEW_OUTPUT'] ?? 'build/ui-review-20261109'}/$name.png',
    );
    await output.parent.create(recursive: true);
    await output.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
