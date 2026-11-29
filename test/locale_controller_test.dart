import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/providers/locale_controller.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_locale');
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

  test('LocaleController exposes the persisted language and notifies on change',
      () async {
    final storage = FakeStorageService();
    final controller = LocaleController(storage: storage);

    expect(controller.language, 'en');
    expect(controller.locale, const Locale('en'));

    var notifications = 0;
    controller.addListener(() => notifications++);

    await controller.setLanguage('fr');

    expect(controller.language, 'fr');
    expect(controller.locale, const Locale('fr'));
    expect(notifications, 1);
    expect(storage.savedLanguage, 'fr');
  });

  test('a new controller reads the language persisted by the previous one',
      () async {
    final storage = FakeStorageService();
    final first = LocaleController(storage: storage);
    await first.setLanguage('fr');
    first.dispose();

    final second = LocaleController(storage: storage);
    expect(second.language, 'fr');
    second.dispose();
  });

  testWidgets('switching the controller to fr rebuilds the app in French',
      (WidgetTester tester) async {
    final controller = LocaleController(storage: FakeStorageService());
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<LocaleController>.value(
        value: controller,
        child: Consumer<LocaleController>(
          builder: (context, localeController, _) {
            return MaterialApp(
              locale: localeController.locale,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Center(
                  child: Builder(
                    builder: (context) => Text(AppLocalizations.of(context)!.chatHowCanIHelp),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    expect(find.text('How can I help you study today?'), findsOneWidget);

    controller.setLanguage('fr');
    await tester.pumpAndSettle();

    expect(find.text('How can I help you study today?'), findsNothing);
    expect(find.text('Comment puis-je vous aider à étudier aujourd\'hui ?'),
        findsOneWidget);
  });
}
