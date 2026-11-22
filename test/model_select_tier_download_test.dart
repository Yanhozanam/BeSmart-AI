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
    tempDir = await Directory.systemTemp.createTemp('besmartai_select_tier');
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

  test('selecting a download tier leaves a live model ready', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    addTearDown(service.dispose);

    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentModel.status, svc.ModelStatus.ready);

    service.selectTierForDownload(ModelTier.standard);
    await pumpAsync();

    expect(service.currentModel.status, svc.ModelStatus.ready,
        reason: 'the Lite model is still answering; the app must not claim '
            'that the model is missing');
    expect(service.currentTier, ModelTier.lite,
        reason: 'currentTier is the live tier, not the next download target');
    expect(manager.info.status, ModelStatus.ready);
    expect(manager.activeTier, ModelTier.lite);
    expect(manager.pendingDownloadTier, ModelTier.standard);
    expect(await manager.generateStream('q').toList(), <String>['lite']);
  });

  test('selecting a download tier with nothing loaded targets it', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    addTearDown(service.dispose);

    expect(service.currentModel.status, svc.ModelStatus.missing);

    service.selectTierForDownload(ModelTier.standard);

    expect(service.currentModel.status, svc.ModelStatus.missing);
    expect(service.currentTier, ModelTier.standard);
    expect(manager.pendingDownloadTier, ModelTier.standard);
  });
}
