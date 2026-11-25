import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/device_info.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/onboarding_controller.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_onboarding_ctl');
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

  OnboardingController controllerWith({
    required int ramMB,
    required int freeStorageMB,
    FakeStorageService? storage,
    ModelManager? manager,
  }) {
    return OnboardingController(
      storage: storage ?? FakeStorageService(),
      modelManager: manager ??
          ModelManager.forTesting(
            skipModelVerification: true,
            createService: (_, __, ___) =>
                RecordingLLMService(tokens: const ['answer']),
          ),
      detectDevice: () async =>
          DeviceInfo(ramMB: ramMB, freeStorageMB: freeStorageMB),
    );
  }

  test('check selects the recommended tier and records the Standard gate',
      () async {
    final small = controllerWith(ramMB: 4095, freeStorageMB: 8000);
    await small.check();
    expect(small.isChecking, isFalse);
    expect(small.canRunStandard, isFalse);
    expect(small.recommendedTier, ModelTier.lite);
    expect(small.selectedTier, ModelTier.lite);

    final exactlyEnough = controllerWith(ramMB: 4096, freeStorageMB: 5000);
    await exactlyEnough.check();
    expect(exactlyEnough.canRunStandard, isTrue);
    expect(exactlyEnough.recommendedTier, ModelTier.standard);
    expect(exactlyEnough.selectedTier, ModelTier.standard);
  });

  test('selectTier changes only the selection and notifies once', () async {
    final controller = controllerWith(ramMB: 4096, freeStorageMB: 8000);
    await controller.check();
    var notifications = 0;
    controller.addListener(() => notifications++);

    controller.selectTier(ModelTier.lite);
    expect(controller.selectedTier, ModelTier.lite);
    expect(controller.recommendedTier, ModelTier.standard);
    expect(notifications, 1);

    // Selecting the same tier again is a no-op.
    controller.selectTier(ModelTier.lite);
    expect(notifications, 1);
  });

  test('finish persists the choice and goes to chat only for the loaded tier',
      () async {
    final storage = FakeStorageService();
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const ['answer']),
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);

    final controller = controllerWith(
      ramMB: 4096,
      freeStorageMB: 8000,
      storage: storage,
      manager: manager,
    );
    await controller.check();
    controller.selectTier(ModelTier.lite);

    expect(await controller.finish(), isTrue);
    expect(storage.onboardingDoneSaved, isTrue);
    expect(storage.savedTier, ModelTier.lite);

    // A different tier is not loaded, so the app must go through Download.
    controller.selectTier(ModelTier.standard);
    expect(await controller.finish(), isFalse);
    expect(storage.savedTier, ModelTier.standard);
  });
}
