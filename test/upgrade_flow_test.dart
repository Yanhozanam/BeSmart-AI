import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

/// Same as [FakePathProvider] but answers after a real delay, which is what a
/// slow disk or a busy CI machine looks like to the manager. A fixed count of
/// zero-duration pumps cannot outlast it; an explicit signal can.
class _SlowPathProvider extends FakePathProvider {
  _SlowPathProvider(String dir) : super(dir);

  @override
  Future<String?> getApplicationDocumentsPath() async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    return dir;
  }
}

void main() {
  late Directory tempDir;
  late File liteFile;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_upgrade');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
    liteFile = File(
      '${tempDir.path}/${ModelConfig.fileNameForTier(ModelTier.lite)}',
    );
    await liteFile.writeAsBytes(const [1, 2, 3, 4]);
  });

  tearDown(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  test('a successful upgrade switches first and removes the old file after',
      () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) =>
          RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final outcome = await service.upgradeTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.switched);
    expect(service.currentTier, ModelTier.standard);
    expect(manager.activeTier, ModelTier.standard);
    expect(manager.isReady, isTrue);
    expect(await liteFile.exists(), isFalse,
        reason: 'the old tier file is removed once the new model is live');
  });

  test('the old tier file survives while the switch is still running',
      () async {
    // A real disk can take longer than any fixed number of event-loop turns.
    // This provider models that so the wait below cannot pass by luck.
    PathProviderPlatform.instance = _SlowPathProvider(tempDir.path);
    final standard = GatedLLMService(
      tier: ModelTier.standard,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.standard
          ? standard
          : RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final upgrading = service.upgradeTier(ModelTier.standard);
    await standard.initializeStarted.future;
    expect(standard.initializeCalls, 1,
        reason: 'the new tier initialization is in progress');

    expect(await liteFile.exists(), isTrue,
        reason: 'deleting before the switch succeeds would lose the working '
            'model if the switch fails');

    standard.release();
    expect(await upgrading, svc.ModelSwitchOutcome.switched);
    expect(await liteFile.exists(), isFalse);
  });

  test('a failed upgrade keeps the old model live and deletes nothing',
      () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.lite
          ? RecordingLLMService(tokens: const ['lite answer'])
          : RecordingLLMService(
              initializeError: StateError('standard is not installed'),
            ),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final outcome = await service.upgradeTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.failed);
    expect(service.currentTier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
    expect(manager.isReady, isTrue);
    expect(await liteFile.exists(), isTrue,
        reason: 'a failed switch must not delete anything');
    expect(await manager.generateStream('q').toList(), ['lite answer']);
  });

  test('an upgrade during a generation is refused and deletes nothing',
      () async {
    final controller = StreamController<String>();
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => tier == ModelTier.lite
          ? ControlledLLMService(controller)
          : RecordingLLMService(tokens: const ['standard']),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final subscription = manager.generateStream('q').listen((_) {});
    await pumpAsync();

    final outcome = await service.upgradeTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.refusedGenerating);
    expect(service.currentTier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
    expect(await liteFile.exists(), isTrue);

    await controller.close();
    await subscription.cancel();
    await pumpAsync();
  });
}
