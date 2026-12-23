import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/screens/download_screen.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/download_fake.dart';

void main() {
  testWidgets('renders the controller state and delegates cancel',
      (WidgetTester tester) async {
    final api = FakeDownloadApi()
      ..info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite)
      ..downloadGate = Completer<void>();
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DownloadScreen(
          manager: api,
          partialSize: (tier) async => null,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Setting up BeSmart'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump();

    expect(
      find.text('Download interrupted.\nTap Retry to try again.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    expect(api.cancelDownloadCalls, 1);

    api.downloadGate!.complete();
    await tester.pump();
  });

  testWidgets('a failed download never shows raw errors or file paths',
      (WidgetTester tester) async {
    final api = FakeDownloadApi()
      ..info = const ModelInfo(status: ModelStatus.missing, tier: ModelTier.lite)
      ..downloadGate = Completer<void>();
    addTearDown(api.dispose);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: DownloadScreen(manager: api, partialSize: (tier) async => null),
      ),
    );
    await tester.pump();
    api.downloadGate!.completeError(
      Exception('/data/user/0/secret-model.gguf failed'),
    );
    await tester.pump();
    await tester.pump();

    expect(find.textContaining('secret-model'), findsNothing);
    expect(find.textContaining('Exception'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });
}
