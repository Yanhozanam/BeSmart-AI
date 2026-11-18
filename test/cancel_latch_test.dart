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
    tempDir = await Directory.systemTemp.createTemp('besmartai_cancel_latch');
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

  test('cancel then edit then regenerate all end idle', () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);
    final storage = FakeStorageService();
    final provider = ChatProvider(storage: storage, modelManager: manager);

    final sending = provider.sendMessage('question');
    await pumpAsync();
    expect(service.controllers, hasLength(1));

    await provider.cancelGeneration();
    await sending;
    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);

    final editing = provider.editMessage(0, 'edited question');
    await pumpAsync();
    expect(service.controllers, hasLength(2));
    service.latest.add('edited answer');
    await service.latest.close();
    await editing;

    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(provider.messages.where((m) => m.isStreaming), isEmpty);
    expect(provider.messages.last.content, 'edited answer');

    final regenerating = provider.regenerateLastResponse();
    await pumpAsync();
    expect(service.controllers, hasLength(3));
    service.latest.add('regenerated answer');
    await service.latest.close();
    await regenerating;

    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(provider.messages.last.content, 'regenerated answer');
  });

  test('a stream error ends idle and reports the failure', () async {
    final service = RecordingLLMService(
      streamError: StateError('inference failed'),
    );
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);
    final provider = ChatProvider(storage: FakeStorageService(), modelManager: manager);

    await provider.sendMessage('question');

    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(provider.messages.last.content, contains('something went wrong'));
  });

  test('an exception while starting the stream ends idle', () async {
    final service = SyncThrowingLLMService();
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);
    final provider = ChatProvider(storage: FakeStorageService(), modelManager: manager);

    await provider.sendMessage('question');

    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(provider.messages.last.content, contains('something went wrong'));
  });

  test('entry points wait for a cancel to finish, then work normally',
      () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final storage = FakeStorageService();
    final finalWriteGate = Completer<void>();
    storage.finalWriteGate = finalWriteGate;

    final provider = ChatProvider(storage: storage, modelManager: manager);

    final sending = provider.sendMessage('first question');
    await pumpAsync();
    service.controllers[0].add('partial');
    await pumpAsync();

    // The cancel is suspended in its finalize write.
    final cancelling = provider.cancelGeneration();
    await pumpAsync();
    expect(storage.finalWriteStarted.isCompleted, isTrue);

    // Editing in that window is refused; it must not half-start a new stream.
    await provider.editMessage(0, 'second question');
    await pumpAsync();
    expect(service.controllers, hasLength(1));
    expect(provider.isGenerating, isTrue);

    finalWriteGate.complete();
    await cancelling;
    await sending;
    expect(provider.state, ChatState.idle);

    // Once the cancel is done, the same edit starts and finishes normally.
    final editing = provider.editMessage(0, 'second question');
    await pumpAsync();
    expect(service.controllers, hasLength(2));

    service.controllers[1].add('complete answer');
    await service.controllers[1].close();
    await editing;

    expect(provider.state, ChatState.idle);
    expect(provider.isGenerating, isFalse);
    expect(provider.messages.last.content, 'complete answer');
  });
}
