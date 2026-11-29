import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/providers/locale_controller.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/screens/settings_screen.dart';
import 'package:be_smart_ai/services/device_info.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart';

import 'support/app_fakes.dart';
import 'support/settings_fake.dart';

late Directory _tempDir;

Future<void> _pumpFrame(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_settings');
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

  Future<ScriptedModelProvider> pumpApp(
    WidgetTester tester, {
    required FakeStorageService storage,
    required DeviceInfo device,
    ScriptedModelProvider? provider,
  }) async {
    final owner = provider ?? scriptedProvider(storage: storage);
    addTearDown(owner.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ModelProvider>.value(
        value: owner,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(
            storage: storage,
            detectDevice: () async => device,
            downloadScreenBuilder: () =>
                const SizedBox(key: ValueKey('fake-download')),
          ),
        ),
      ),
    );
    await _pumpFrame(tester);
    return owner;
  }

  testWidgets(
      'a Standard switch on a small device asks for a resource warning and, when '
      'cancelled, changes nothing', (WidgetTester tester) async {
    final storage = FakeStorageService();
    final provider = await pumpApp(
      tester,
      storage: storage,
      device: DeviceInfo(ramMB: 2048, freeStorageMB: 1000),
    );

    await tester.ensureVisible(find.text('Standard Tier'));
    await tester.pump();
    await tester.tap(find.text('Standard Tier'));
    await _pumpFrame(tester);

    expect(find.text('Resource Warning'), findsOneWidget);
    expect(provider.upgradedTiers, isEmpty);

    await tester.tap(find.text('Cancel'));
    await _pumpFrame(tester);

    expect(find.text('Switch Model Tier'), findsNothing);
    expect(find.text('Lite Tier'), findsOneWidget);
    expect(provider.upgradedTiers, isEmpty);
    expect(storage.savedTier, isNull);
  });

  testWidgets(
      'confirming a failed switch persists the tier and opens the download '
      'screen', (WidgetTester tester) async {
    final storage = FakeStorageService();
    final provider = await pumpApp(
      tester,
      storage: storage,
      device: DeviceInfo(ramMB: 8192, freeStorageMB: 20000),
    );
    provider.switchOutcome = ModelSwitchOutcome.failed;

    await tester.ensureVisible(find.text('Standard Tier'));
    await tester.pump();
    await tester.tap(find.text('Standard Tier'));
    await _pumpFrame(tester);

    expect(find.text('Switch Model Tier'), findsOneWidget);
    await tester.tap(find.text('Switch'));
    await _pumpFrame(tester);

    expect(provider.upgradedTiers, [ModelTier.standard]);
    expect(storage.savedTier, ModelTier.standard);
    expect(provider.downloadTargets, [ModelTier.standard]);
    expect(find.byKey(const ValueKey('fake-download')), findsOneWidget);
  });

  testWidgets(
      'a switch refused while generating asks to wait and changes nothing',
      (WidgetTester tester) async {
    final storage = FakeStorageService();
    final provider = await pumpApp(
      tester,
      storage: storage,
      device: DeviceInfo(ramMB: 8192, freeStorageMB: 20000),
    );
    provider.switchOutcome = ModelSwitchOutcome.refusedGenerating;

    await tester.ensureVisible(find.text('Standard Tier'));
    await tester.pump();
    await tester.tap(find.text('Standard Tier'));
    await _pumpFrame(tester);

    expect(find.text('Switch Model Tier'), findsOneWidget);
    await tester.tap(find.text('Switch'));
    await _pumpFrame(tester);

    expect(find.text('Model in use'), findsOneWidget);
    expect(provider.downloadTargets, isEmpty);
    expect(storage.savedTier, isNull);

    await tester.tap(find.text('OK'));
    await _pumpFrame(tester);
    expect(find.text('Model in use'), findsNothing);
  });

  testWidgets('deleting the model refuses while it is the active tier',
      (WidgetTester tester) async {
    final provider = await pumpApp(
      tester,
      storage: FakeStorageService(),
      device: DeviceInfo(ramMB: 8192, freeStorageMB: 20000),
    );
    provider.deleteOutcome = false;

    await tester.ensureVisible(find.text('Delete Model'));
    await tester.pump();
    await tester.tap(find.text('Delete Model'));
    await _pumpFrame(tester);

    expect(find.text('Delete Model'), findsWidgets);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await _pumpFrame(tester);

    expect(find.text('Model in use'), findsOneWidget);
    expect(provider.deleteCalls, 1);
  });

  testWidgets('a failed delete reports the failing files',
      (WidgetTester tester) async {
    final provider = await pumpApp(
      tester,
      storage: FakeStorageService(),
      device: DeviceInfo(ramMB: 8192, freeStorageMB: 20000),
    );
    provider.deleteError = ModelDeletionFailed(
      ModelTier.lite,
      <String>['/tmp/models/model.bin (access denied)'],
    );

    await tester.ensureVisible(find.text('Delete Model'));
    await tester.pump();
    await tester.tap(find.text('Delete Model'));
    await _pumpFrame(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await _pumpFrame(tester);

    expect(find.text('Delete failed'), findsOneWidget);
    expect(find.textContaining('model.bin'), findsOneWidget);
  });

  testWidgets('a successful delete closes the confirmation',
      (WidgetTester tester) async {
    final provider = await pumpApp(
      tester,
      storage: FakeStorageService(),
      device: DeviceInfo(ramMB: 8192, freeStorageMB: 20000),
    );
    provider.deleteOutcome = true;

    await tester.ensureVisible(find.text('Delete Model'));
    await tester.pump();
    await tester.tap(find.text('Delete Model'));
    await _pumpFrame(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await _pumpFrame(tester);

    expect(find.text('Delete failed'), findsNothing);
    expect(find.text('Model in use'), findsNothing);
    expect(provider.deleteCalls, 1);
  });

  testWidgets('the language tile persists the selection',
      (WidgetTester tester) async {
    final storage = FakeStorageService();
    final localeController = LocaleController(storage: storage);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<LocaleController>.value(
              value: localeController),
          ChangeNotifierProvider<ModelProvider>.value(
              value: scriptedProvider()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(storage: storage),
        ),
      ),
    );
    addTearDown(localeController.dispose);
    await _pumpFrame(tester);

    expect(find.text('English'), findsOneWidget);
    expect(find.text('Français'), findsOneWidget);

    await tester.tap(find.text('Français'));
    await _pumpFrame(tester);

    expect(localeController.language, 'fr');
    expect(storage.savedLanguage, 'fr');
  });
}
