import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

const int _fixtureSize = 1000100;
final Uint8List _fixture = Uint8List.fromList(
  List<int>.generate(_fixtureSize, (int i) => (i * 31 + 7) & 0xff),
);
final String _fixtureSha256 = sha256.convert(_fixture).toString();

ModelIntegrityConfig _tinyCatalog() => ModelIntegrityConfig(
      sizeForTier: (_) => _fixture.length,
      sha256ForTier: (_) => _fixtureSha256,
    );

/// Installs a catalog-sized file and its marker so startup trusts it.
Future<void> _install(ModelTier tier) async {
  final File file = File(await ModelConfig.modelPathForTier(tier));
  await file.writeAsBytes(_fixture);
  await ModelIntegrity.writeMarker(
    file,
    tierName: tier.name,
    size: _fixture.length,
    sha256Hex: _fixtureSha256,
  );
}

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_switch_live');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
  });

  tearDown(() async {
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may still hold a handle briefly; harmless for a temp dir.
    }
  });

  test('a switch to a tier that is not installed keeps the live model',
      () async {
    await _install(ModelTier.lite);

    var created = 0;
    final List<RecordingLLMService> services = <RecordingLLMService>[];
    final manager = ModelManager.forTesting(
      integrity: _tinyCatalog(),
      createService: (_, __, ___) {
        created++;
        final service = RecordingLLMService(tokens: const <String>['lite']);
        services.add(service);
        return service;
      },
    );
    final List<ModelStatus> statuses = <ModelStatus>[];
    final subscription =
        manager.statusStream.listen((ModelInfo info) => statuses.add(info.status));
    addTearDown(subscription.cancel);

    await manager.initialize(tier: ModelTier.lite);
    await pumpAsync();
    expect(manager.info.status, ModelStatus.ready);
    expect(created, 1);
    statuses.clear();

    await manager.initialize(tier: ModelTier.standard);
    await pumpAsync();

    expect(created, 1,
        reason: 'the working Lite model must not be torn down and rebuilt');
    expect(manager.info.status, ModelStatus.ready);
    expect(manager.info.tier, ModelTier.lite);
    expect(manager.activeTier, ModelTier.lite);
    expect(services.single.disposed, isFalse);
    expect(statuses, isNot(contains(ModelStatus.notLoaded)),
        reason: 'a live model must never be reported as not loaded');
    expect(await manager.generateStream('q').toList(), <String>['lite']);
  });

  test('a switch to an installed tier still swaps the service', () async {
    await _install(ModelTier.lite);
    await _install(ModelTier.standard);

    var created = 0;
    final manager = ModelManager.forTesting(
      integrity: _tinyCatalog(),
      createService: (_, __, tier) {
        created++;
        return RecordingLLMService(tokens: <String>[tier.name]);
      },
    );

    await manager.initialize(tier: ModelTier.lite);
    await pumpAsync();
    expect(created, 1);

    await manager.initialize(tier: ModelTier.standard);
    await pumpAsync();

    expect(created, 2);
    expect(manager.info.status, ModelStatus.ready);
    expect(manager.info.tier, ModelTier.standard);
    expect(manager.activeTier, ModelTier.standard);
    expect(await manager.generateStream('q').toList(), <String>['standard']);
  });
}
