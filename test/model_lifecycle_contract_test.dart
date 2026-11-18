import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_lifecycle');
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

  test('a failed reload reports the model that is really active', () async {
    final lite = RecordingLLMService(tokens: const ['lite answer']);
    final failing = RecordingLLMService(
      initializeError: StateError('unreadable weights'),
    );
    var calls = 0;
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => calls++ == 0 ? lite : failing,
    );

    await manager.loadModelForTesting(tier: ModelTier.lite);

    final reloaded = await manager.reloadModel(tier: ModelTier.standard);

    expect(reloaded, isFalse,
        reason: 'the requested tier is not the one that loaded');
    expect(manager.info.tier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
    expect(manager.isReady, isTrue);
    expect(manager.info.errorMessage, contains('unreadable weights'));
    expect(await manager.generateStream('q').toList(), ['lite answer']);
  });

  test('deleting the active tier is refused before anything is disposed',
      () async {
    final lite = RecordingLLMService(tokens: const ['lite answer']);
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => lite,
    );

    await manager.loadModelForTesting(tier: ModelTier.lite);

    await expectLater(
      manager.deleteModel(ModelTier.lite),
      throwsA(isA<ActiveModelDeletionRefused>()),
    );

    expect(lite.disposed, isFalse,
        reason: 'the live service must not be disposed');
    expect(manager.isReady, isTrue);
    expect(manager.info.tier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
    expect(await manager.generateStream('q').toList(), ['lite answer']);

    // A tier that is not active can be removed; the live model survives.
    await manager.deleteModel(ModelTier.standard);

    expect(lite.disposed, isFalse);
    expect(manager.isReady, isTrue);
    expect(manager.info.tier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
  });
}
