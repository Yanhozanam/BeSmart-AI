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
    tempDir = await Directory.systemTemp.createTemp('besmartai_tier_switch');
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

  test('a switch during generation is refused and the generation completes',
      () async {
    final controller = StreamController<String>();
    final lite = ControlledLLMService(controller);
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.lite
          ? lite
          : RecordingLLMService(tokens: const ['standard answer']),
    );
    final modelService = svc.ModelService(manager: manager);

    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(modelService.currentTier, ModelTier.lite);
    expect(modelService.currentModel.status, svc.ModelStatus.ready);

    final received = <String>[];
    final done = Completer<void>();
    manager.generateStream('question').listen(
          received.add,
          onDone: done.complete,
        );
    await pumpAsync();
    expect(manager.isGenerating, isTrue);

    final svc.ModelSwitchOutcome outcome = await modelService.setTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.refusedGenerating);
    expect(manager.info.tier, ModelTier.lite);
    expect(manager.info.isReady, isTrue);
    expect(modelService.currentTier, ModelTier.lite);
    expect(lite.disposed, isFalse);

    // The generation is untouched: it still delivers its tokens and ends.
    controller.add('partial');
    await controller.close();
    await done.future;
    await pumpAsync();
    expect(received, ['partial']);
    expect(manager.isGenerating, isFalse);
    expect(manager.info.tier, ModelTier.lite);

    // Once nothing is generating, the same switch succeeds.
    final svc.ModelSwitchOutcome switched = await modelService.setTier(ModelTier.standard);
    expect(switched, svc.ModelSwitchOutcome.switched);
    expect(manager.info.tier, ModelTier.standard);
    expect(modelService.currentTier, ModelTier.standard);
    expect(modelService.currentModel.status, svc.ModelStatus.ready);
  });
}
