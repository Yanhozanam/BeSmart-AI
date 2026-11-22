import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

/// Locks the observable model-state transitions before the two state types
/// (model_manager.ModelInfo and model_service.ModelInfo) are merged into one.
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_state');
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

  test('a fresh service reports no model file', () {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);

    expect(service.currentModel.status, svc.ModelStatus.missing);
    expect(service.currentModel.tier, ModelTier.standard);
    expect(service.currentModel.progress, 0.0);
    expect(service.isModelReady(ModelTier.standard), isFalse);
  });

  test('a load moves the state to ready for the requested tier', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    expect(service.currentModel.status, svc.ModelStatus.missing);

    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    expect(service.currentModel.status, svc.ModelStatus.ready);
    expect(service.currentModel.tier, ModelTier.lite);
    expect(service.currentModel.progress, 1.0);
    expect(service.isModelReady(ModelTier.lite), isTrue);
    expect(service.isModelReady(ModelTier.standard), isFalse);
  });

  test('a failed load reports loadFailed and stays not ready', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => RecordingLLMService(
        initializeError: StateError('weights unreadable'),
      ),
    );
    final service = svc.ModelService(manager: manager);

    await expectLater(
      manager.loadModelForTesting(tier: ModelTier.lite),
      throwsA(isA<StateError>()),
    );
    await pumpAsync();

    expect(service.currentModel.status, svc.ModelStatus.loadFailed);
    expect(service.currentModel.status, isNot(svc.ModelStatus.missing),
        reason: 'the file was present; only the load failed');
    expect(service.currentModel.error, contains('weights unreadable'));
    expect(service.isModelReady(ModelTier.lite), isFalse);

    await service.loadState();
    expect(service.currentModel.status, svc.ModelStatus.loadFailed,
        reason: 'loadState must keep the failure reason, not collapse it');
  });

  test('a failed switch with nothing loaded reports loadFailed', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => RecordingLLMService(
        initializeError: StateError('weights unreadable'),
      ),
    );
    final service = svc.ModelService(manager: manager);

    final outcome = await service.setTier(ModelTier.lite);
    await pumpAsync();

    expect(outcome, svc.ModelSwitchOutcome.failed);
    expect(service.currentModel.status, svc.ModelStatus.loadFailed);
    expect(service.currentModel.status, isNot(svc.ModelStatus.notLoaded),
        reason: 'a load that threw is a failure, not a pending load');
  });

  test('an installed model that is still loading reports not loaded, not missing',
      () async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );
    final service = svc.ModelService(manager: manager);

    unawaited(manager.initialize(tier: ModelTier.lite));
    await pumpAsync();

    expect(manager.info.status, svc.ModelStatus.notLoaded);
    expect(service.currentModel.status, svc.ModelStatus.notLoaded);
    expect(service.currentModel.status, isNot(svc.ModelStatus.missing),
        reason: 'the file exists; it is simply not loaded yet');
    expect(service.isModelReady(ModelTier.lite), isFalse);
  });

  test('a missing file reports missing, not load failed', () async {
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const <String>[]),
    );

    final reloaded = await manager.reloadModel(tier: ModelTier.lite);
    await pumpAsync();

    expect(reloaded, isFalse);
    expect(manager.info.status, svc.ModelStatus.missing);
    expect(manager.info.status, isNot(svc.ModelStatus.loadFailed));
  });

  test('a tier switch readies the new tier', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    final outcome = await service.setTier(ModelTier.standard);
    await pumpAsync();

    expect(outcome, svc.ModelSwitchOutcome.switched);
    expect(service.currentModel.status, svc.ModelStatus.ready);
    expect(service.currentModel.tier, ModelTier.standard);
    expect(service.isModelReady(ModelTier.standard), isTrue);
  });

  test('selecting a tier for download leaves the live model serving', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, tier) => RecordingLLMService(tokens: [tier.name]),
    );
    final service = svc.ModelService(manager: manager);
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    service.selectTierForDownload(ModelTier.standard);

    expect(service.currentTier, ModelTier.lite,
        reason: 'currentTier is the live tier, not the download target');
    expect(service.currentModel.status, svc.ModelStatus.ready,
        reason: 'the live model still answers; the app must not claim it is '
            'missing');
    expect(manager.pendingDownloadTier, ModelTier.standard);
    // The download target changed, but Lite is still the model that answers.
    expect(manager.activeTier, ModelTier.lite);
    expect(await manager.generateStream('q').toList(), ['lite']);
  });

  test('exactly one model info class and one status enum exist in lib', () {
    final declarations = <String, List<String>>{};
    final declaration =
        RegExp(r'^\s*(?:abstract\s+|sealed\s+|final\s+)?(?:class|enum)\s+(\w+)');

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File) continue;
      final path = entity.path.replaceAll('\\', '/');
      // Generated localizations are not hand-written source.
      if (!path.endsWith('.dart') || path.startsWith('lib/l10n/')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final match = declaration.firstMatch(lines[i]);
        if (match == null) continue;
        final name = match.group(1)!;
        if (name.endsWith('ModelInfo') || name.endsWith('ModelStatus')) {
          declarations
              .putIfAbsent(name, () => <String>[])
              .add('$path:${i + 1}');
        }
      }
    }

    expect(declarations.keys.where((n) => n.endsWith('ModelInfo')), hasLength(1),
        reason: 'one model state class only, found: $declarations');
    expect(
        declarations.keys.where((n) => n.endsWith('ModelStatus')), hasLength(1),
        reason: 'one model status enum only, found: $declarations');
  });
}
