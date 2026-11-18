import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_cancel_owner');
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

  test('an older cancel resolving late cannot end a newer generation',
      () async {
    final service = MultiStreamLLMService();
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => service,
    );
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final storage = FakeStorageService();
    final finalWriteGate = Completer<void>();
    storage.finalWriteGate = finalWriteGate;

    final provider = ChatProvider(storage: storage, modelManager: manager);

    // Generation 0 is streaming.
    final sending0 = provider.sendMessage('first question');
    await pumpAsync();
    service.controllers[0].add('stale partial');
    await pumpAsync();

    // Cancel A claims generation 0 and suspends in its finalize write.
    final cancelA = provider.cancelGeneration();
    await pumpAsync();
    expect(storage.finalWriteStarted.isCompleted, isTrue,
        reason: 'cancel A must be suspended in the finalize write');
    expect(provider.isGenerating, isTrue);

    // A second cancel finds no streaming message, finishes immediately and
    // returns the UI to idle while cancel A is still pending.
    await provider.cancelGeneration();
    await pumpAsync();
    expect(provider.state, ChatState.idle);

    // The user starts a new generation inside cancel A's window.
    final sending1 = provider.sendMessage('second question');
    await pumpAsync();
    expect(service.controllers, hasLength(2));
    service.controllers[1].add('new partial ');
    await pumpAsync();
    expect(provider.state, ChatState.loading);

    // Cancel A now resolves, holding references it captured before the new
    // generation existed.
    finalWriteGate.complete();
    await cancelA;
    await sending0;
    await pumpAsync();

    expect(provider.isGenerating, isTrue,
        reason: 'the older cancel must not complete the newer generation');
    expect(provider.state, ChatState.loading);
    expect(provider.messages.last.content, 'new partial ',
        reason: 'the newer generation keeps streaming after the stale cancel');

    service.controllers[1].add('and complete');
    await service.controllers[1].close();
    await sending1;
    await pumpAsync();

    expect(provider.messages.last.content, 'new partial and complete');
    expect(provider.state, ChatState.idle);
  });
}
