import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/screens/onboarding_screen.dart';
import 'package:be_smart_ai/services/device_info.dart';
import 'package:be_smart_ai/l10n/app_localizations.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// Characterization of the onboarding screen before its logic moves into a
/// controller: the device check, the recommended tier and tier selection.
void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_onboarding');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
  });

  tearDownAll(() async {
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  Future<void> waitForDeviceCheck(WidgetTester tester) async {
    await tester.pump();
    expect(find.byType(PageView), findsOneWidget);
  }

  Widget screen() {
    return MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: OnboardingScreen(
        detectDevice: () async =>
            DeviceInfo(ramMB: 4096, freeStorageMB: 2048),
      ),
    );
  }

  Future<void> goToModelPage(WidgetTester tester) async {
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Choose Your Model'), findsOneWidget);
  }

  testWidgets('shows a spinner while checking, then the first page',
      (WidgetTester tester) async {
    await tester.pumpWidget(screen());

    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await waitForDeviceCheck(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Works Offline'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
  });

  testWidgets('recommends Lite and warns about Standard on a small device',
      (WidgetTester tester) async {
    await tester.pumpWidget(screen());
    await waitForDeviceCheck(tester);
    await goToModelPage(tester);

    // The test platform reports 4096 MB RAM and no readable free space, so
    // the Standard gate fails and Lite is recommended.
    expect(find.text('Lite Tier'), findsOneWidget);
    expect(find.text('Standard Tier'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(
      find.text('Standard tier requires 4 GB+ RAM and 5 GB+ storage.'),
      findsOneWidget,
    );
    expect(find.textContaining('WiFi recommended.'), findsOneWidget);
  });

  testWidgets('selecting Standard updates the selection and download warning',
      (WidgetTester tester) async {
    await tester.pumpWidget(screen());
    await waitForDeviceCheck(tester);
    await goToModelPage(tester);

    await tester.ensureVisible(find.text('Standard Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Standard Tier'));
    await tester.pumpAndSettle();

    expect(find.textContaining('WiFi strongly recommended'), findsOneWidget);
    expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
  });
}
