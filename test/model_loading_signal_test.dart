import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

/// A model whose load finishes only when the test says so.
class _SlowService extends RecordingLLMService {
  _SlowService(this.gate) : super(tokens: const []);
  final Completer<void> gate;

  @override
  Future<void> initialize() => gate.future;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_loading');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
  });

  tearDownAll(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Harmless for a temp dir.
    }
  });

  test('loading is true only while a model is being loaded', () async {
    final gate = Completer<void>();
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => _SlowService(gate),
    );
    expect(manager.loading.value, isFalse);

    final load = manager.loadModelForTesting(tier: ModelTier.lite);
    expect(manager.loading.value, isTrue);

    gate.complete();
    await load;
    expect(manager.loading.value, isFalse);
  });
}
