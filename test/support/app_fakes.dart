import 'dart:async';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/services/llm_service.dart';
import 'package:be_smart_ai/services/storage_service.dart';

/// PathProvider that points every directory at a single temp folder.
class FakePathProvider with MockPlatformInterfaceMixin implements PathProviderPlatform {
  FakePathProvider(this.dir);

  final String dir;

  @override
  Future<String?> getApplicationDocumentsPath() async => dir;

  @override
  Future<String?> getTemporaryPath() async => dir;

  @override
  Future<String?> getApplicationSupportPath() async => dir;

  @override
  Future<String?> getLibraryPath() async => dir;

  @override
  Future<String?> getDownloadsPath() async => null;

  @override
  Future<String?> getExternalStoragePath() async => null;

  @override
  Future<List<String>?> getExternalCachePaths() async => null;

  @override
  Future<List<String>?> getExternalStoragePaths({StorageDirectory? type}) async => null;

  @override
  Future<String?> getApplicationCachePath() async => dir;
}

/// In-memory StorageService whose writes and deletes can be gated or failed.
class FakeStorageService implements StorageService {
  final List<Message> _persisted = [];

  /// Language the app last persisted (or that the current session uses).
  String? savedLanguage;

  /// Gate applied to user-message writes (the first await in sendMessage).
  Completer<void>? userWriteGate;

  /// Gate applied to finalized assistant writes (the finalize await).
  Completer<void>? finalWriteGate;

  /// When set, the next finalized assistant write throws this.
  Object? failNextFinalWrite;

  /// When set, the next user-message write throws this.
  Object? failNextUserWrite;

  /// When set, the next write of any kind throws this (used by retrySave).
  Object? failNextAdd;

  /// When set, the next deleteMessage call throws this.
  Object? failNextDelete;

  final Completer<void> finalWriteStarted = Completer<void>();

  List<Message> get persisted => List.unmodifiable(_persisted);

  @override
  List<Message> getMessages() => List.of(_persisted)
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

  @override
  Future<void> addMessage(Message message) async {
    final genericFailure = failNextAdd;
    if (genericFailure != null) {
      failNextAdd = null;
      throw genericFailure;
    }
    if (message.isUser) {
      final gate = userWriteGate;
      if (gate != null) await gate.future;
      final failure = failNextUserWrite;
      if (failure != null) {
        failNextUserWrite = null;
        throw failure;
      }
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
    final failure = failNextDelete;
    if (failure != null) {
      failNextDelete = null;
      throw failure;
    }
    _persisted.removeWhere((m) => m.id == id);
  }

  @override
  Future<void> clearMessages() async {
    _persisted.clear();
  }

  @override
  String getLanguage() => savedLanguage ?? 'en';

  @override
  Future<void> setLanguage(String lang) async {
    savedLanguage = lang;
  }

  @override
  ModelTier getModelTier() => ModelTier.lite;

  bool onboardingDoneSaved = false;
  ModelTier? savedTier;

  @override
  Future<void> setModelTier(ModelTier tier) async {
    savedTier = tier;
  }

  @override
  bool getOnboardingDone() => true;

  @override
  Future<void> setOnboardingDone() async {
    onboardingDoneSaved = true;
  }

  @override
  Future<void> setDeviceInfo(Map<String, dynamic> info) async {}

  @override
  Map<String, dynamic>? getDeviceInfo() => null;

  @override
  Future<void> init() async {}
}

/// Deterministic service that records every prompt it is given.
class RecordingLLMService implements LLMService {
  RecordingLLMService({
    this.tokens = const <String>['answer'],
    this.initializeError,
    this.streamError,
  });

  final List<String> tokens;
  final List<String> prompts = <String>[];

  bool disposed = false;
  int initializeCalls = 0;
  int generateStreamCalls = 0;
  Object? initializeError;
  Object? streamError;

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
    prompts.add(prompt);
    final error = streamError;
    if (error != null) return Stream<String>.error(error);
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

/// Service whose generation stream is driven explicitly by the test.
class ControlledLLMService implements LLMService {
  ControlledLLMService(this.controller, {this.initializeError});

  final StreamController<String> controller;
  final Object? initializeError;

  bool disposed = false;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize() async {
    final error = initializeError;
    if (error != null) throw error;
  }

  @override
  Stream<String> generateStream(String prompt) => controller.stream;

  @override
  Future<String> generateResponse(String input) => controller.stream.join();

  @override
  void cancel() {}

  @override
  void dispose() {
    disposed = true;
  }
}

/// Service that hands out a fresh single-subscription stream per generation,
/// so a test can cancel one generation and still drive the next one.
class MultiStreamLLMService implements LLMService {
  final List<StreamController<String>> controllers = <StreamController<String>>[];

  bool disposed = false;

  StreamController<String> get latest => controllers.last;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize() async {}

  @override
  Stream<String> generateStream(String prompt) {
    final controller = StreamController<String>();
    controllers.add(controller);
    return controller.stream;
  }

  @override
  Future<String> generateResponse(String input) async => '';

  @override
  void cancel() {}

  @override
  void dispose() {
    disposed = true;
  }
}

/// Service that fails synchronously when a stream is requested.
class SyncThrowingLLMService extends RecordingLLMService {
  @override
  Stream<String> generateStream(String prompt) {
    throw StateError('backend refused to start');
  }
}

/// Records how many initializations overlap.
class ConcurrencyProbe {
  int active = 0;
  int maxActive = 0;

  void enter() {
    active++;
    if (active > maxActive) maxActive = active;
  }

  void leave() {
    active--;
  }
}

/// Service that reports concurrency while waiting on a test-controlled gate.
class GatedLLMService implements LLMService {
  GatedLLMService({
    required this.tier,
    required this.probe,
    this.initializeError,
  });

  final ModelTier tier;
  final ConcurrencyProbe probe;
  final Object? initializeError;
  final Completer<void> gate = Completer<void>();

  /// Completes as soon as [initialize] is entered. A test can wait on this
  /// instead of guessing how many event-loop turns a real file check needs.
  final Completer<void> initializeStarted = Completer<void>();

  bool disposed = false;
  int initializeCalls = 0;
  int streamCalls = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize() async {
    initializeCalls++;
    if (!initializeStarted.isCompleted) initializeStarted.complete();
    probe.enter();
    try {
      await gate.future;
      final error = initializeError;
      if (error != null) throw error;
    } finally {
      probe.leave();
    }
  }

  void release() {
    if (!gate.isCompleted) gate.complete();
  }

  @override
  Stream<String> generateStream(String prompt) {
    streamCalls++;
    return Stream<String>.value(tier.name);
  }

  @override
  Future<String> generateResponse(String input) async => tier.name;

  @override
  void cancel() {}

  @override
  void dispose() {
    disposed = true;
  }
}

/// Lets queued microtasks and real file checks run without real waiting.
/// Named pumpAsync to avoid colliding with package:test's pumpEventQueue.
///
/// A generation may reach the backend only after a few real filesystem calls;
/// 12 turns were not always enough when test files run in parallel.
Future<void> pumpAsync([int times = 40]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}
