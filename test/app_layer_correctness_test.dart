import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/llm_service.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/storage_service.dart';

late Directory _tempDir;

class _FakePathProvider with MockPlatformInterfaceMixin implements PathProviderPlatform {
  @override
  Future<String?> getApplicationDocumentsPath() async => _tempDir.path;

  @override
  Future<String?> getTemporaryPath() async => _tempDir.path;

  @override
  Future<String?> getApplicationSupportPath() async => _tempDir.path;

  @override
  Future<String?> getLibraryPath() async => _tempDir.path;

  @override
  Future<String?> getDownloadsPath() async => null;

  @override
  Future<String?> getExternalStoragePath() async => null;

  @override
  Future<List<String>?> getExternalCachePaths() async => null;

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) async => null;

  @override
  Future<String?> getApplicationCachePath() async => _tempDir.path;
}

/// In-memory stand-in for the Hive-backed singleton. Writes can be gated and
/// made to fail so the ordering and error paths are deterministic.
class _FakeStorageService implements StorageService {
  final List<Message> _persisted = [];

  /// Gate applied to user-message writes (the first await in sendMessage).
  Completer<void>? userWriteGate;

  /// Gate applied to finalized assistant writes (the finalize await).
  Completer<void>? finalWriteGate;

  /// When set, the next finalized assistant write throws this instead of
  /// completing, then the flag is cleared.
  Object? failNextFinalWrite;

  final Completer<void> finalWriteStarted = Completer<void>();

  List<Message> get persisted => List.unmodifiable(_persisted);

  @override
  List<Message> getMessages() => List.of(_persisted)
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

  @override
  Future<void> addMessage(Message message) async {
    if (message.isUser) {
      final gate = userWriteGate;
      if (gate != null) await gate.future;
    } else if (!message.isStreaming) {
      if (!finalWriteStarted.isCompleted) finalWriteStarted.complete();
      final gate = finalWriteGate;
      if (gate != null) await gate.future;
      final failure = failNextFinalWrite;
      if (failure != null) {
        failNextFinalWrite = null;
        throw failure;
      }
    }
    _persisted.removeWhere((m) => m.id == message.id);
    _persisted.add(message);
  }

  @override
  Future<void> deleteMessage(String id) async {
    _persisted.removeWhere((m) => m.id == id);
  }

  @override
  Future<void> clearMessages() async {
    _persisted.clear();
  }

  @override
  String getLanguage() => 'en';

  @override
  Future<void> setLanguage(String lang) async {}

  @override
  ModelTier getModelTier() => ModelTier.lite;

  @override
  Future<void> setModelTier(ModelTier tier) async {}

  @override
  bool getOnboardingDone() => true;

  @override
  Future<void> setOnboardingDone() async {}

  @override
  Future<void> setDeviceInfo(Map<String, dynamic> info) async {}

  @override
  Map<String, dynamic>? getDeviceInfo() => null;

  @override
  Future<void> init() async {}
}

/// Deterministic LLM service: no timers, no native loading.
class _FakeLLMService implements LLMService {
  _FakeLLMService({
    this.tokens = const <String>[],
    this.initializeError,
  });

  final List<String> tokens;
  final Object? initializeError;

  bool disposed = false;
  int initializeCalls = 0;
  int generateStreamCalls = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    final error = initializeError;
    if (error != null) throw error;
  }

  @override
  Stream<String> generateStream(String prompt) {
    generateStreamCalls++;
    return Stream<String>.fromIterable(tokens);
  }

  @override
  Future<String> generateResponse(String input) async => tokens.join();

  @override
  void cancel() {}

  @override
  void dispose() {
    disposed = true;
  }
}

/// Builds a manager whose services come from [queue] in order, reusing the
/// last entry once the queue is exhausted (a failing load may retry once).
ModelManager _managerWithQueue(List<_FakeLLMService> queue) {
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
    PathProviderPlatform.instance = _FakePathProvider();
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
      final storage = _FakeStorageService();
      final userWriteGate = Completer<void>();
      storage.userWriteGate = userWriteGate;

      final service = _FakeLLMService(tokens: ['Hello ', 'world']);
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
      final storage = _FakeStorageService();
      final finalWriteGate = Completer<void>();
      storage.finalWriteGate = finalWriteGate;

      final service = _FakeLLMService(tokens: ['Durable ', 'answer']);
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

    test('a failed finalized write is surfaced and leaves the chat idle',
        () async {
      final storage = _FakeStorageService();
      storage.failNextFinalWrite = StateError('disk full');

      final service = _FakeLLMService(tokens: ['Partial ', 'answer']);
      final manager = _managerWithQueue([service]);
      await manager.loadModelForTesting(tier: ModelTier.lite);

      final provider = ChatProvider(storage: storage, modelManager: manager);

      await provider.sendMessage('question');

      expect(provider.state, ChatState.idle);
      expect(provider.isGenerating, isFalse);

      final assistant = provider.messages.where((m) => !m.isUser).toList();
      // The generated answer is kept, finalized, and followed by the
      // user-visible error response.
      expect(assistant.first.content, 'Partial answer');
      expect(assistant.first.isStreaming, isFalse);
      expect(assistant.last.content, contains('something went wrong'));

      // The error response itself is persisted; the failure did not vanish.
      expect(storage.persisted.last.content, contains('something went wrong'));
    });
  });

  group('B2 - failed model switch recovery', () {
    test('a failed switch keeps the previous service and stays ready',
        () async {
      final lite = _FakeLLMService(tokens: ['lite answer']);
      final failingStandard =
          _FakeLLMService(initializeError: StateError('corrupt model'));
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
      final lite = _FakeLLMService(tokens: ['lite answer']);
      final standard = _FakeLLMService(tokens: ['standard answer']);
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
