import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/main.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/startup_controller.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// The startup hint is a pure UI timer: it must appear only after the
/// threshold and must disappear as soon as the load leaves `notLoaded`.
void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_startup_slow');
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

  testWidgets('the slow-load hint appears only after the threshold',
      (WidgetTester tester) async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );
    final controller = StartupController(
      manager: manager,
      resolveTier: () async => ModelTier.lite,
    );
    addTearDown(controller.dispose);

    unawaited(manager.initialize(tier: ModelTier.lite));
    controller.start();
    await tester.pumpWidget(const SizedBox());

    // Let the real file probes reach the gated service.
    for (var i = 0; i < 100 && gated.initializeCalls == 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    expect(gated.initializeCalls, 1);
    expect(manager.info.status, ModelStatus.notLoaded);
    expect(controller.isSlow, isFalse);

    await tester.pump(const Duration(seconds: 19));
    expect(controller.isSlow, isFalse);

    await tester.pump(const Duration(seconds: 1));
    expect(controller.isSlow, isTrue);

    // A load that completes clears the hint, even after it appeared.
    gated.release();
    await tester.pump();
    expect(manager.info.status, ModelStatus.ready);
    expect(controller.isSlow, isFalse);
  });

  testWidgets('Retry reloads the resolved tier', (WidgetTester tester) async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );
    unawaited(manager.initialize(tier: ModelTier.lite));

    final reloaded = <ModelTier>[];
    final controller = StartupController(
      manager: manager,
      resolveTier: () async => ModelTier.lite,
      reload: (tier) async {
        reloaded.add(tier);
        return false;
      },
    );
    controller.start();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 20));
    expect(controller.isSlow, isTrue);

    await controller.retry();

    expect(reloaded, [ModelTier.lite]);
    expect(controller.isRetrying, isFalse);
    // Dispose here so the retry's fresh hint timer is not left pending.
    controller.dispose();
  });

  testWidgets('the app shows the hint and a Retry button after 20 s',
      (WidgetTester tester) async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );

    await tester.pumpWidget(
      BeSmartAIApp(storage: FakeStorageService(), modelManager: manager),
    );

    expect(find.text('Getting BeSmart ready…'), findsOneWidget);
    expect(find.text('Taking longer than usual'), findsNothing);

    // Let the real startup probes reach the gated service.
    for (var i = 0; i < 100 && gated.initializeCalls == 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    expect(gated.initializeCalls, 1);

    await tester.pump(const Duration(seconds: 19));
    expect(find.text('Taking longer than usual'), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Taking longer than usual'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
  });
}
