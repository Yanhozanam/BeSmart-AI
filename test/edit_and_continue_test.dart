import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/screens/chat_screen.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

Future<ChatProvider> _openChat(WidgetTester tester) async {
  final storage = FakeStorageService();
  await storage.addMessage(
    Message(
      id: '1',
      content: 'Old question',
      isUser: true,
      timestamp: DateTime(2026),
    ),
  );
  await storage.addMessage(
    Message(
      id: '2',
      content: 'Old reply',
      isUser: false,
      timestamp: DateTime(2026, 1, 2),
    ),
  );
  final chat = ChatProvider(storage: storage);
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ChatProvider>.value(value: chat),
        ChangeNotifierProvider(create: (_) => ModelProvider()),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChatScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.longPress(find.text('Old question'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Edit'));
  await tester.pumpAndSettle();
  return chat;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_edit');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Harmless for a temp dir.
    }
  });

  testWidgets('editing changes nothing until Send, and Cancel keeps all',
      (tester) async {
    final chat = await _openChat(tester);
    expect(chat.messages.length, 2);

    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(chat.messages.length, 2);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });

  testWidgets('sending an edit replaces the question and its old reply',
      (tester) async {
    final chat = await _openChat(tester);
    await tester.enterText(find.byType(TextField), 'New question');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final texts = chat.messages.map((m) => m.content).toList();
    expect(texts.first, 'New question');
    expect(texts, isNot(contains('Old question')));
    expect(texts, isNot(contains('Old reply')));
  });

  test('Continue is sent in French when the app is in French', () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => service,
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);
    final storage = FakeStorageService()..savedLanguage = 'fr';
    final provider = ChatProvider(storage: storage, modelManager: manager);

    final first = provider.sendMessage('question');
    await pumpAsync();
    service.latest.add('partiel');
    await pumpAsync();
    await provider.cancelGeneration();
    await first;

    final continued = provider.continueResponse();
    await pumpAsync();
    expect(
      provider.messages.where((m) => m.isUser).last.content,
      'Continue ta réponse.',
    );
    service.latest.add('suite');
    await service.latest.close();
    await continued;
  });
}
