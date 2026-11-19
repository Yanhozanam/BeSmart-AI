import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/main.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;

/// A model load that never finishes must not delay the first frame.
void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_startup');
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

  testWidgets('the first frame builds while the model load never finishes',
      (WidgetTester tester) async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );

    // The load is started from the widget tree, after the first build is
    // already scheduled. No pumpAndSettle: the gate is still holding it.
    await tester.pumpWidget(
      BeSmartAIApp(storage: FakeStorageService(), modelManager: manager),
    );

    expect(find.text('Getting BeSmart ready…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // Let the real file checks and device probe finish on the real event
    // loop; the service itself stays blocked on its gate.
    for (var i = 0; i < 100 && gated.initializeCalls == 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.idle();
    expect(gated.initializeCalls, 1,
        reason: 'the background load must be running');
    expect(manager.info.status, ModelStatus.notLoaded);
    expect(manager.isReady, isFalse);
  });

  test('main starts the app without awaiting a model load', () {
    final source = File('lib/main.dart').readAsStringSync();

    // The load belongs to the widget tree, never to main(): awaiting it there
    // would put the native backend back in front of the first frame.
    expect(
      source.contains('ModelManager().initialize'),
      isFalse,
      reason: 'main must not start or await the model load',
    );
    expect(source.contains('runApp(const BeSmartAIApp())'), isTrue);
  });

  test('a send while the model is loading is refused, not queued', () async {
    final gated = GatedLLMService(
      tier: ModelTier.lite,
      probe: ConcurrencyProbe(),
    );
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => gated,
    );
    unawaited(manager.initialize(tier: ModelTier.lite));
    for (var i = 0; i < 100 && gated.initializeCalls == 0; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(gated.initializeCalls, 1,
        reason: 'skipModelVerification must let the gated service be reached');
    expect(manager.info.status, ModelStatus.notLoaded);

    final storage = FakeStorageService();
    final provider = ChatProvider(storage: storage, modelManager: manager);

    await provider.sendMessage('hello');

    expect(provider.messages, hasLength(2));
    final refusal = provider.messages.last;
    expect(refusal.isUser, isFalse);
    expect(refusal.content.toLowerCase(), contains('still loading'));
    expect(gated.streamCalls, 0, reason: 'nothing may be generated yet');
    expect(provider.state, ChatState.idle);
    expect(provider.messages.whereType<Message>().any((m) => m.isStreaming),
        isFalse);
  });
}
