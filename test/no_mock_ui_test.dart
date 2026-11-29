import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/screens/download_screen.dart';
import 'package:be_smart_ai/screens/settings_screen.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;
import 'package:be_smart_ai/services/storage_service.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// Fails if any text the user can read mentions a mock fallback.
void _expectNoMockText(WidgetTester tester) {
  final RegExp mock = RegExp('mock', caseSensitive: false);
  final Iterable<Text> texts = tester.widgetList<Text>(find.byType(Text));
  for (final Text text in texts) {
    final String? data = text.data;
    if (data != null) {
      expect(
        mock.hasMatch(data),
        isFalse,
        reason: 'visible text "$data" still advertises a mock fallback',
      );
    }
    final InlineSpan? span = text.textSpan;
    if (span != null) {
      expect(
        mock.hasMatch(span.toPlainText()),
        isFalse,
        reason: 'visible text "${span.toPlainText()}" still advertises a '
            'mock fallback',
      );
    }
  }
}

Widget _actions({required bool isLoadError}) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: DownloadErrorActions(
        isLoadError: isLoadError,
        isDownloading: false,
        isVerifying: false,
        isTrustError: false,
        canVerify: false,
        onRetry: () {},
        onVerify: () {},
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_no_mock_ui');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
    await StorageService().init();
  });

  tearDownAll(() async {
    await Hive.close();
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  testWidgets('the download load-error state offers no mock fallback',
      (WidgetTester tester) async {
    await tester.pumpWidget(_actions(isLoadError: true));

    _expectNoMockText(tester);
    expect(find.text('Retry'), findsOneWidget);
    expect(
        find.textContaining('Continue with', findRichText: true), findsNothing);
  });

  testWidgets('the download generic-error state offers no mock fallback',
      (WidgetTester tester) async {
    await tester.pumpWidget(_actions(isLoadError: false));

    _expectNoMockText(tester);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('the delete confirmation offers no mock fallback',
      (WidgetTester tester) async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) =>
          RecordingLLMService(tokens: <String>[tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    final provider = ModelProvider(service: service);
    addTearDown(provider.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<ModelProvider>.value(
        value: provider,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const SettingsScreen(),
        ),
      ),
    );
    // The Debug Info section creates a fresh future on every build, so
    // pumpAndSettle would never settle. Fixed pumps are enough here.
    await tester.pump();

    await tester.runAsync(
      () => manager.loadModelForTesting(tier: ModelTier.lite),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Delete Model'), findsOneWidget);
    await tester.ensureVisible(find.text('Delete Model'));
    await tester.pump();
    await tester.tap(find.text('Delete Model'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    _expectNoMockText(tester);
    expect(find.textContaining('Remove the downloaded'), findsOneWidget);
  });
}
