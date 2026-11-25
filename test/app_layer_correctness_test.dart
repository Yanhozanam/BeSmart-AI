import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// Builds a manager whose services come from [queue] in order, reusing the
/// last entry once the queue is exhausted (a failing load may retry once).
ModelManager _managerWithQueue(List<RecordingLLMService> queue) {
  var index = 0;
  return ModelManager.forTesting(createService: (_, __, ___) {
    final service = queue[index < queue.length ? index : queue.length - 1];
    index++;
    return service;
  });
}

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_correctness');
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

  group('B1 - double-send race', () {
    test('a second send is rejected during the first send\'s storage await',
        () async {
      final storage = FakeStorageService();
      final userWriteGate = Completer<void>();
      storage.userWriteGate = userWriteGate;

      final service = RecordingLLMService(tokens: ['Hello ', 'world']);
      final manager = _managerWithQueue([service]);
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final provider = ChatProvider(storage: storage, modelManager: manager);

      // First send is suspended on the gated user-message write. The
      // generation slot must already be claimed at this point.
      final first = provider.sendMessage('first question');
      expect(provider.isGenerating, isTrue);
      expect(provider.state, ChatState.loading);

      // Second send lands inside that asynchronous window and must be refused.
      await provider.sendMessage('second question');

      expect(provider.messages.where((m) => m.isUser), hasLength(1));
      expect(provider.messages.single.content, 'first question');
      expect(service.generateStreamCalls, 0);

      userWriteGate.complete();
      await first;

      // Exactly one generation ran and finalized its own message.
      expect(service.generateStreamCalls, 1);
      expect(provider.state, ChatState.idle);
      expect(provider.isGenerating, isFalse);
      expect(provider.messages.where((m) => m.isStreaming), isEmpty);

      final assistant = provider.messages.where((m) => !m.isUser).toList();
      expect(assistant, hasLength(1));
      expect(assistant.single.content, 'Hello world');
      expect(assistant.single.isStreaming, isFalse);

      // Only the first generation's assistant message was persisted.
      expect(storage.persisted.where((m) => !m.isUser), hasLength(1));
      expect(storage.persisted.last.content, 'Hello world');
    });
  });

  group('B3 - finalization persistence', () {
    test('the generation completes only after the finalized write lands',
        () async {
      final storage = FakeStorageService();
      final finalWriteGate = Completer<void>();
      storage.finalWriteGate = finalWriteGate;

      final service = RecordingLLMService(tokens: ['Durable ', 'answer']);
      final manager = _managerWithQueue([service]);
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final provider = ChatProvider(storage: storage, modelManager: manager);

      final sending = provider.sendMessage('question');

      // The write has been entered but is not finished: the generation must
      // not be reported complete yet.
      await storage.finalWriteStarted.future;
      expect(provider.state, ChatState.loading);
      expect(storage.persisted.where((m) => !m.isUser), isEmpty);

      finalWriteGate.complete();
      await sending;

      expect(provider.state, ChatState.idle);
      final persistedAssistant =
          storage.persisted.where((m) => !m.isUser).toList();
      expect(persistedAssistant, hasLength(1));
      expect(persistedAssistant.single.content, 'Durable answer');
      expect(persistedAssistant.single.isStreaming, isFalse);
    });

    test('a failed finalized write keeps the reply flagged and adds no error',
        () async {
      final storage = FakeStorageService();
      storage.failNextFinalWrite = StateError('disk full');

      final service = RecordingLLMService(tokens: ['Partial ', 'answer']);
      final manager = _managerWithQueue([service]);
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final provider = ChatProvider(storage: storage, modelManager: manager);

      await provider.sendMessage('question');

      expect(provider.state, ChatState.idle);
      expect(provider.isGenerating, isFalse);

      final assistant = provider.messages.where((m) => !m.isUser).toList();
      // The generated answer is kept and finalized, but flagged for retry. A
      // storage failure never fabricates an error reply in the transcript.
      expect(assistant, hasLength(1));
      expect(assistant.single.content, 'Partial answer');
      expect(assistant.single.isStreaming, isFalse);
      expect(assistant.single.saveFailed, isTrue);
      expect(
        provider.messages.any((m) => m.content.contains('something went wrong')),
        isFalse,
      );

      // Nothing reached storage, so a reload cannot show a half state.
      expect(storage.persisted.any((m) => !m.isUser), isFalse);
    });
  });

  group('B2 - failed model switch recovery', () {
    test('a failed switch keeps the previous service and stays ready',
        () async {
      final lite = RecordingLLMService(tokens: ['lite answer']);
      final failingStandard =
          RecordingLLMService(initializeError: StateError('corrupt model'));
      final manager = _managerWithQueue([lite, failingStandard]);

      await manager.loadModelForTesting(tier: ModelTier.lite);
      expect(manager.isReady, isTrue);
      expect(manager.info.tier, ModelTier.lite);

      await expectLater(
        manager.loadModelForTesting(tier: ModelTier.standard),
        throwsA(isA<StateError>()),
      );

      // The working Lite model survived the failed Standard initialization.
      expect(lite.disposed, isFalse);
      expect(manager.isReady, isTrue);
      expect(manager.info.tier, ModelTier.lite);
      expect(manager.info.errorMessage, contains('corrupt model'));
      expect(await manager.generateStream('q').toList(), ['lite answer']);
    });

    test('a successful switch swaps in the new service and disposes the old',
        () async {
      final lite = RecordingLLMService(tokens: ['lite answer']);
      final standard = RecordingLLMService(tokens: ['standard answer']);
      final manager = _managerWithQueue([lite, standard]);

      await manager.loadModelForTesting(tier: ModelTier.lite);
      expect(lite.disposed, isFalse);

      await manager.loadModelForTesting(tier: ModelTier.standard);

      expect(lite.disposed, isTrue);
      expect(standard.disposed, isFalse);
      expect(manager.isReady, isTrue);
      expect(manager.info.tier, ModelTier.standard);
      expect(
        await manager.generateStream('q').toList(),
        ['standard answer'],
      );
    });
  });
}
