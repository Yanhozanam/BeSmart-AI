import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/screens/chat_screen.dart';
import 'package:be_smart_ai/screens/download_screen.dart';
import 'package:be_smart_ai/screens/onboarding_screen.dart';
import 'package:be_smart_ai/screens/settings_screen.dart';
import 'package:be_smart_ai/services/device_info.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';
import 'support/download_fake.dart';
import 'support/settings_fake.dart';

void main() {
  const locales = <Locale>[Locale('en'), Locale('fr')];

  Future<void> pumpLocalized(
    WidgetTester tester,
    Locale locale,
    Widget child, {
    double textScale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: KeyedSubtree(
          key: ValueKey('${locale.languageCode}-$textScale'),
          child: child,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('onboarding renders three localized strings in en and fr',
      (tester) async {
    for (final locale in locales) {
      await pumpLocalized(
        tester,
        locale,
        OnboardingScreen(
          storage: FakeStorageService(),
          detectDevice: () async =>
              DeviceInfo(ramMB: 4096, freeStorageMB: 4096),
        ),
      );
      final l10n = lookupAppLocalizations(locale);
      expect(find.text(l10n.onboardingWorksOffline), findsOneWidget);
      expect(find.text(l10n.onboardingNoProblem), findsOneWidget);
      expect(find.text(l10n.onboardingNext), findsOneWidget);
      final exception = tester.takeException();
      expect(exception, isNull, reason: exception?.toString());
    }

    await pumpLocalized(
      tester,
      const Locale('fr'),
      OnboardingScreen(
        storage: FakeStorageService(),
        detectDevice: () async => DeviceInfo(ramMB: 4096, freeStorageMB: 4096),
      ),
      textScale: 1.3,
    );
    expect(
        find.text(
            lookupAppLocalizations(const Locale('fr')).onboardingWorksOffline),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('download screen renders three localized strings in en and fr',
      (tester) async {
    for (final locale in locales) {
      final api = FakeDownloadApi()
        ..info = const ModelInfo(status: ModelStatus.missing)
        ..downloadGate = Completer<void>();
      addTearDown(api.dispose);
      await pumpLocalized(
        tester,
        locale,
        DownloadScreen(manager: api, partialSize: (_) async => null),
      );
      final l10n = lookupAppLocalizations(locale);
      expect(find.text(l10n.downloadSettingUp), findsOneWidget);
      expect(
        find.text(l10n.downloadCancel),
        findsOneWidget,
        reason:
            '${locale.languageCode}: ${tester.widgetList<Text>(find.byType(Text)).map((text) => text.data ?? text.textSpan?.toPlainText()).join(' | ')}',
      );
      await tester.tap(find.text(l10n.downloadCancel));
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.downloadRetryButton), findsOneWidget);
      final exception = tester.takeException();
      expect(exception, isNull, reason: exception?.toString());
      api.downloadGate!.complete();
    }

    final api = FakeDownloadApi()
      ..info = const ModelInfo(status: ModelStatus.missing)
      ..downloadGate = Completer<void>();
    addTearDown(api.dispose);
    await pumpLocalized(
      tester,
      const Locale('fr'),
      DownloadScreen(manager: api, partialSize: (_) async => null),
      textScale: 1.3,
    );
    expect(
        find.text(lookupAppLocalizations(const Locale('fr')).downloadSettingUp),
        findsOneWidget);
    final exception = tester.takeException();
    expect(exception, isNull, reason: exception?.toString());
    api.downloadGate!.complete();
  });

  Future<void> pumpChat(
      WidgetTester tester, Locale locale, double scale) async {
    final model = scriptedProvider();
    final chat = ChatProvider(storage: FakeStorageService());
    addTearDown(model.dispose);
    addTearDown(chat.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ModelProvider>.value(value: model),
          ChangeNotifierProvider<ChatProvider>.value(value: chat),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: const ChatScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> expectChatStrings(WidgetTester tester, Locale locale) async {
    final l10n = lookupAppLocalizations(locale);
    expect(find.text(l10n.chatTitle), findsOneWidget);
    expect(find.text(l10n.chatHowCanIHelp), findsOneWidget);
    expect(find.text(l10n.chatSuggestionExplainConcept), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('chat screen renders three English strings', (tester) async {
    await pumpChat(tester, const Locale('en'), 1);
    await expectChatStrings(tester, const Locale('en'));
  });

  testWidgets('chat screen renders three French strings', (tester) async {
    await pumpChat(tester, const Locale('fr'), 1);
    await expectChatStrings(tester, const Locale('fr'));
  });

  testWidgets('French chat screen has no exception at text scale 1.3',
      (tester) async {
    await pumpChat(tester, const Locale('fr'), 1.3);
    await expectChatStrings(tester, const Locale('fr'));
  });

  Future<void> pumpSettings(
      WidgetTester tester, Locale locale, double scale) async {
    final model = scriptedProvider();
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider<ModelProvider>.value(value: model)],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: SettingsScreen(storage: FakeStorageService()),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
  }

  Future<void> expectSettingsStrings(WidgetTester tester, Locale locale) async {
    final l10n = lookupAppLocalizations(locale);
    expect(find.text(l10n.settingsTitle), findsOneWidget);
    expect(find.text(l10n.settingsLanguage), findsOneWidget);
    expect(find.text(l10n.settingsModelTier), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('settings screen renders three English strings', (tester) async {
    await pumpSettings(tester, const Locale('en'), 1);
    await expectSettingsStrings(tester, const Locale('en'));
  });

  testWidgets('settings screen renders three French strings', (tester) async {
    await pumpSettings(tester, const Locale('fr'), 1);
    await expectSettingsStrings(tester, const Locale('fr'));
  });

  testWidgets('French settings screen has no exception at text scale 1.3',
      (tester) async {
    await pumpSettings(tester, const Locale('fr'), 1.3);
    await expectSettingsStrings(tester, const Locale('fr'));
  });
}
