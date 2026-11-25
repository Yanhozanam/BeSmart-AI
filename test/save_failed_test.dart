import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

ModelManager _managerWith(RecordingLLMService service) {
  return ModelManager.forTesting(createService: (_, __, ___) => service);
}

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_save_failed');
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

  test('a failed user write keeps the message flagged and still answers',
      () async {
    final storage = FakeStorageService();
    storage.failNextUserWrite = StateError('disk full');
    final manager = _managerWith(RecordingLLMService(tokens: const ['answer']));
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final provider = ChatProvider(storage: storage, modelManager: manager);
    await provider.sendMessage('question');

    expect(provider.messages.first.isUser, isTrue);
    expect(provider.messages.first.saveFailed, isTrue);
    expect(provider.messages.last.content, 'answer');
    expect(provider.messages.last.saveFailed, isFalse);
    expect(provider.state, ChatState.idle);
    expect(storage.persisted.any((m) => m.isUser), isFalse);
    expect(storage.persisted.any((m) => !m.isUser), isTrue);
  });

  test('a failed assistant write keeps the reply flagged and adds no error',
      () async {
    final storage = FakeStorageService();
    storage.failNextFinalWrite = StateError('disk full');
    final manager = _managerWith(RecordingLLMService(tokens: const ['answer']));
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final provider = ChatProvider(storage: storage, modelManager: manager);
    await provider.sendMessage('question');

    final assistant = provider.messages.last;
    expect(assistant.isUser, isFalse);
    expect(assistant.content, 'answer');
    expect(assistant.saveFailed, isTrue);
    expect(assistant.isStreaming, isFalse);
    expect(
      provider.messages.where((m) => m.content.contains('something went wrong')),
      isEmpty,
    );
    expect(provider.state, ChatState.idle);
    expect(storage.persisted.any((m) => !m.isUser), isFalse);
  });

  test('retrySave clears the flag after a successful write', () async {
    final storage = FakeStorageService();
    storage.failNextFinalWrite = StateError('disk full');
    final manager = _managerWith(RecordingLLMService(tokens: const ['answer']));
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final provider = ChatProvider(storage: storage, modelManager: manager);
    await provider.sendMessage('question');
    final index = provider.messages.length - 1;
    expect(provider.messages[index].saveFailed, isTrue);

    await provider.retrySave(index);

    expect(provider.messages[index].saveFailed, isFalse);
    expect(storage.persisted.any((m) => m.id == provider.messages[index].id),
        isTrue);
  });

  test('retrySave keeps the flag when the retry also fails', () async {
    final storage = FakeStorageService();
    storage.failNextFinalWrite = StateError('disk full');
    final manager = _managerWith(RecordingLLMService(tokens: const ['answer']));
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final provider = ChatProvider(storage: storage, modelManager: manager);
    await provider.sendMessage('question');
    final index = provider.messages.length - 1;

    storage.failNextAdd = StateError('still full');
    await provider.retrySave(index);

    expect(provider.messages[index].saveFailed, isTrue);
    expect(storage.persisted.any((m) => !m.isUser), isFalse);
  });

  test('continueResponse sends Continue only after a stopped reply', () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final provider = ChatProvider(
      storage: FakeStorageService(),
      modelManager: manager,
    );
    final first = provider.sendMessage('question');
    await pumpAsync();
    service.latest.add('partial');
    await pumpAsync();
    await provider.cancelGeneration();
    await first;

    expect(provider.messages.last.wasStopped, isTrue);

    final continued = provider.continueResponse();
    await pumpAsync();
    final continueTurns = provider.messages
        .where((m) => m.isUser && m.content == 'Continue')
        .toList();
    expect(continueTurns, hasLength(1));

    service.latest.add('rest');
    await service.latest.close();
    await continued;

    expect(provider.messages.last.isUser, isFalse);
    expect(provider.messages.last.content, 'rest');
  });

  test('continueResponse does nothing when the last reply finished normally',
      () async {
    final manager = _managerWith(RecordingLLMService(tokens: const ['done']));
    await manager.loadModelForTesting(tier: ModelTier.lite);
    final provider = ChatProvider(
      storage: FakeStorageService(),
      modelManager: manager,
    );

    await provider.sendMessage('question');
    expect(provider.messages.last.wasStopped, isFalse);
    final before = provider.messages.length;

    await provider.continueResponse();

    expect(provider.messages.length, before);
    expect(provider.messages.any((m) => m.content == 'Continue'), isFalse);
  });

  test('continueResponse adds nothing while a reply is still streaming',
      () async {
    final controller = StreamController<String>();
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => ControlledLLMService(controller),
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);
    final provider = ChatProvider(
      storage: FakeStorageService(),
      modelManager: manager,
    );

    final sending = provider.sendMessage('question');
    await pumpAsync();
    expect(provider.isGenerating, isTrue);

    await provider.continueResponse();
    expect(provider.messages.any((m) => m.content == 'Continue'), isFalse);

    controller.add('answer');
    await controller.close();
    await sending;
  });
}
