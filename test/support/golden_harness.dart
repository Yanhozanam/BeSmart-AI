import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/theme/graphite_theme.dart';

const double goldenPhoneWidth = 360;
const double goldenPhoneHeight = 800;
const double goldenDevicePixelRatio = 2;

const List<String> interFontAssets = <String>[
  'assets/fonts/Inter-Regular.ttf',
  'assets/fonts/Inter-Medium.ttf',
  'assets/fonts/Inter-SemiBold.ttf',
];

final GlobalKey goldenBoundaryKey = GlobalKey();

bool _interLoaded = false;

/// Loads the bundled Inter faces into the test engine under the family name
/// used by [buildGraphiteTheme].
Future<void> loadInterFonts() async {
  if (_interLoaded) {
    return;
  }
  final loader = FontLoader('Inter');
  for (final asset in interFontAssets) {
    final ByteData data = await rootBundle.load(asset);
    loader.addFont(Future<ByteData>.value(data));
  }
  await loader.load();
  _interLoaded = true;
}

String goldenScaleLabel(double textScale) => textScale.toStringAsFixed(1);

/// Pumps [child] in the graphite theme on a fixed 360x800 phone at 2x and
/// compares a 2x capture against `test/goldens/<name>_<scale>.png`.
Future<void> pumpGraphiteGolden(
  WidgetTester tester,
  Widget child, {
  required String name,
  required double textScale,
}) async {
  tester.view.physicalSize = const Size(
    goldenPhoneWidth * goldenDevicePixelRatio,
    goldenPhoneHeight * goldenDevicePixelRatio,
  );
  tester.view.devicePixelRatio = goldenDevicePixelRatio;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    RepaintBoundary(
      key: goldenBoundaryKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildGraphiteTheme(),
        builder: (BuildContext context, Widget? appChild) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
            ),
            child: appChild!,
          );
        },
        home: Scaffold(
          body: SafeArea(child: child),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();

  expect(
    tester.takeException(),
    isNull,
    reason: 'widget overflowed at text scale $textScale',
  );

  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(goldenBoundaryKey),
  );
  final ui.Image image = (await tester.runAsync<ui.Image>(
    () => boundary.toImage(pixelRatio: goldenDevicePixelRatio),
  ))!;

  final Uri goldenUri = Directory.current.uri.resolve(
    'test/goldens/${name}_${goldenScaleLabel(textScale)}.png',
  );
  await expectLater(image, matchesGoldenFile(goldenUri));
}
