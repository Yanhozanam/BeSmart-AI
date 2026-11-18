import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_gen_counter');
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

  test('a stream error releases the generation counter', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.lite
          ? RecordingLLMService(streamError: StateError('inference failed'))
          : RecordingLLMService(tokens: const ['standard answer']),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    await expectLater(
      manager.generateStream('question').toList(),
      throwsA(isA<StateError>()),
    );
    await pumpAsync();

    expect(manager.isGenerating, isFalse,
        reason: 'an error must not leave the counter claimed');

    final outcome = await service.setTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.switched,
        reason: 'a leaked counter would refuse every later switch');
    expect(manager.activeTier, ModelTier.standard);
  });

  test('cancelling a stream listener releases the generation counter',
      () async {
    final controller = StreamController<String>();
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.lite
          ? ControlledLLMService(controller)
          : RecordingLLMService(tokens: const ['standard answer']),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final subscription = manager.generateStream('question').listen((_) {});
    await pumpAsync();
    expect(manager.isGenerating, isTrue);

    await subscription.cancel();
    await pumpAsync();

    expect(manager.isGenerating, isFalse,
        reason: 'cancelling the listener must release the counter');

    final outcome = await service.setTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.switched,
        reason: 'a leaked counter would refuse every later switch');
    expect(manager.activeTier, ModelTier.standard);

    await controller.close();
  });
}
