import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

Future<void> _waitUntil(bool Function() condition, String reason) async {
  for (var i = 0; i < 3000; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('timed out waiting for $reason');
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_load_serial');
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

  test('concurrent loads of different tiers never overlap and honour order',
      () async {
    final probe = ConcurrencyProbe();
    final created = <GatedLLMService>[];
    final manager = ModelManager.forTesting(createService: (_, __, tier) {
      final service = GatedLLMService(tier: tier, probe: probe);
      created.add(service);
      return service;
    });
    addTearDown(() {
      for (final service in created) {
        service.release();
      }
    });

    final liteLoad = manager.loadModelForTesting(tier: ModelTier.lite);
    final standardLoad = manager.loadModelForTesting(tier: ModelTier.standard);

    // Only the first load may reach the native factory.
    await _waitUntil(() => created.length >= 1, 'the first load to start');
    await pumpAsync();
    expect(created, hasLength(1), reason: 'loads must be serialized');

    created[0].release();
    await _waitUntil(() => created.length >= 2, 'the second load to start');
    created[1].release();
    await Future.wait([liteLoad, standardLoad]);

    expect(probe.maxActive, 1);
    expect(manager.isReady, isTrue);
    expect(manager.info.tier, ModelTier.standard,
        reason: 'the last requested tier must win');
  });

  test('two concurrent loads of the same tier create one native service',
      () async {
    final probe = ConcurrencyProbe();
    final created = <GatedLLMService>[];
    final manager = ModelManager.forTesting(createService: (_, __, tier) {
      final service = GatedLLMService(tier: tier, probe: probe);
      created.add(service);
      return service;
    });
    addTearDown(() {
      for (final service in created) {
        service.release();
      }
    });

    final first = manager.loadModelForTesting(tier: ModelTier.lite);
    final second = manager.loadModelForTesting(tier: ModelTier.lite);

    await _waitUntil(() => created.isNotEmpty, 'the shared load to start');
    await pumpAsync();
    expect(created, hasLength(1), reason: 'duplicate tier loads must coalesce');
    expect(created.single.initializeCalls, 1);

    created.single.release();
    await Future.wait([first, second]);

    expect(manager.isReady, isTrue);
  });

  test('a throwing load releases the queue for the next load', () async {
    var calls = 0;
    final manager = ModelManager.forTesting(createService: (_, __, tier) {
      calls++;
      // The first operation is allowed to fail both its initial attempt and
      // the 512-context retry; everything after that succeeds.
      final failing = calls <= 2;
      return RecordingLLMService(
        tokens: [tier.name],
        initializeError: failing ? StateError('corrupt model') : null,
      );
    });

    await expectLater(
      manager.loadModelForTesting(tier: ModelTier.standard),
      throwsA(isA<StateError>()),
    );

    await manager.loadModelForTesting(tier: ModelTier.standard);

    expect(calls, 3, reason: 'the retry and the follow-up must both run');
    expect(manager.isReady, isTrue);
    expect(manager.info.tier, ModelTier.standard);
    expect(await manager.generateStream('q').toList(), ['standard']);
  });
}
