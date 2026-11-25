import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

late Directory _tempDir;

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_slot_guard');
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

  test('a switch between the send claim and the first token is refused',
      () async {
    final controller = StreamController<String>();
    final lite = ControlledLLMService(controller);
    var standardCreated = 0;
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) {
        if (tier == ModelTier.standard) {
          standardCreated++;
          return RecordingLLMService(tokens: const <String>['standard']);
        }
        return lite;
      },
    );
    final service = svc.ModelService(manager: manager);
    addTearDown(service.dispose);

    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();
    expect(service.currentTier, ModelTier.lite);

    final storage = FakeStorageService();
    final gate = Completer<void>();
    storage.userWriteGate = gate;
    final chat = ChatProvider(storage: storage, modelManager: manager);
    addTearDown(chat.dispose);

    final sending = chat.sendMessage('hello');
    // The slot is claimed synchronously; the user-message write is gated, so
    // the stream has not been requested yet.
    expect(chat.isGenerating, isTrue);

    final outcome = await service.setTier(ModelTier.standard);

    expect(outcome, svc.ModelSwitchOutcome.refusedGenerating,
        reason: 'the send already owns the live model, even though its first '
            'token has not arrived');
    expect(manager.activeTier, ModelTier.lite);
    expect(standardCreated, 0,
        reason: 'a refused switch must not construct or initialize the target');

    gate.complete();
    await pumpAsync();
    controller.add('lite answer');
    await controller.close();
    await sending;

    expect(chat.messages.last.content, 'lite answer');
    expect(chat.isGenerating, isFalse);
    expect(manager.isGenerating, isFalse,
        reason: 'the finally must release the slot when the send exits');
    expect(manager.activeTier, ModelTier.lite);
  });

  test('the generation slot is released after a failed user write', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) =>
          RecordingLLMService(tokens: <String>[tier.name]),
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    final storage = FakeStorageService();
    final gate = Completer<void>();
    storage.userWriteGate = gate;
    final chat = ChatProvider(storage: storage, modelManager: manager);
    addTearDown(chat.dispose);

    final sending = chat.sendMessage('hello');
    expect(manager.isGenerating, isTrue);

    gate.completeError(StateError('disk full'));
    // Storage failure no longer aborts the turn: the answer still arrives.
    await sending;

    expect(chat.messages.first.saveFailed, isTrue);
    expect(chat.messages.last.content, 'lite');
    expect(manager.isGenerating, isFalse,
        reason: 'the finally must release the slot when the send exits');
    expect(chat.isGenerating, isFalse);
  });

  test('delete, reload and verify refuse while a generation is busy', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) =>
          RecordingLLMService(tokens: <String>[tier.name]),
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    manager.beginGeneration();
    try {
      expect(manager.isGenerating, isTrue);
      expect(await manager.reloadModel(tier: ModelTier.lite), isFalse,
          reason: 'a reload would dispose the service that is answering');
      expect(
        await manager.verifyExistingModel(tier: ModelTier.lite),
        isFalse,
        reason: 'hashing while the model answers would compete for the file',
      );
      await expectLater(
        manager.deleteModel(ModelTier.standard),
        throwsA(isA<ModelBusyException>()),
      );
      await expectLater(
        manager.initialize(tier: ModelTier.standard),
        throwsA(isA<ModelBusyException>()),
      );
    } finally {
      manager.endGeneration();
    }

    expect(manager.isGenerating, isFalse);
    expect(manager.activeTier, ModelTier.lite);
    expect(await manager.reloadModel(tier: ModelTier.lite), isTrue,
        reason: 'the guard must be released when the generation ends');
  });
}
