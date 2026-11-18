import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_callers');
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

  test('ModelService reports a refused active-tier delete instead of lying',
      () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const ['lite answer']),
    );
    // Construct before loading, as the app does at startup, so the status
    // stream event for the loaded tier is observed.
    final modelService = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    final deleted = await modelService.deleteModel();

    expect(deleted, isFalse);
    expect(modelService.currentModel.status, svc.ModelStatus.ready,
        reason: 'the live model must stay ready');
    expect(manager.isReady, isTrue);
    expect(manager.activeTier, ModelTier.lite);
  });

  test('ModelProvider forwards the switch outcome', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final provider = ModelProvider(service: svc.ModelService(manager: manager));
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    final outcome = await provider.switchTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.switched);
    expect(provider.currentTier, ModelTier.standard);
    expect(provider.isReady, isTrue);
  });
}
