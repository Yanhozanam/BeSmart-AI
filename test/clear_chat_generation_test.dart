import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_clear_chat');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  test('clearing mid-generation ignores late tokens and the final event',
      () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final storage = FakeStorageService();
    final provider = ChatProvider(storage: storage, modelManager: manager);

    final sending = provider.sendMessage('question');
    await pumpAsync();
    service.controllers.single.add('partial ');
    await pumpAsync();

    await provider.clearChat();

    expect(provider.messages, isEmpty);
    expect(provider.state, ChatState.idle);

    // Late output from the cancelled generation must not reappear.
    service.controllers.single.add('late token');
    await service.controllers.single.close();
    await sending;
    await pumpAsync();

    expect(provider.messages, isEmpty);
    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(storage.persisted, isEmpty);
  });

  test('clearing while the final write is in flight leaves no stored orphan',
      () async {
    final service = RecordingLLMService(tokens: const ['answer']);
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final storage = FakeStorageService();
    final finalWriteGate = Completer<void>();
    storage.finalWriteGate = finalWriteGate;

    final provider = ChatProvider(storage: storage, modelManager: manager);

    final sending = provider.sendMessage('question');

    // The finalized answer has entered its storage write but is not durable.
    await storage.finalWriteStarted.future;
    await pumpAsync();

    await provider.clearChat();

    expect(provider.messages, isEmpty);
    expect(provider.state, ChatState.idle);

    // Let the in-flight write complete after the clear.
    finalWriteGate.complete();
    await sending;
    await pumpAsync();

    expect(provider.messages, isEmpty,
        reason: 'the cleared chat must stay empty');
    expect(storage.persisted, isEmpty,
        reason: 'a write that was in flight during clearChat must not survive');
    expect(provider.state, ChatState.idle);
  });
}
