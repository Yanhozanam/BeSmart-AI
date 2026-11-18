import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

int _count(String haystack, String needle) =>
    RegExp(RegExp.escape(needle)).allMatches(haystack).length;

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_prompt_history');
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

  test('each send puts the current turn in the prompt exactly once', () async {
    final service = RecordingLLMService(tokens: const ['answer']);
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final provider = ChatProvider(storage: FakeStorageService(), modelManager: manager);

    await provider.sendMessage('first question');
    await provider.sendMessage('second question');

    expect(service.prompts, hasLength(2));
    final first = service.prompts[0];
    final second = service.prompts[1];

    // The first prompt contains only its own user turn.
    expect(_count(first, 'first question'), 1);
    expect(_count(first, 'second question'), 0);

    // The second prompt contains every turn once, in conversation order.
    expect(_count(second, 'first question'), 1);
    expect(_count(second, 'answer'), 1);
    expect(_count(second, 'second question'), 1);
    expect(second.indexOf('first question'), lessThan(second.indexOf('answer')));
    expect(second.indexOf('answer'), lessThan(second.indexOf('second question')));
  });

  test('editMessage puts the edited turn in the prompt exactly once', () async {
    final service = RecordingLLMService(tokens: const ['answer']);
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final provider = ChatProvider(storage: FakeStorageService(), modelManager: manager);

    await provider.sendMessage('first question');
    await provider.sendMessage('second question');
    await provider.editMessage(2, 'edited question');

    expect(service.prompts, hasLength(3));
    final prompt = service.prompts.last;

    expect(_count(prompt, 'edited question'), 1);
    expect(_count(prompt, 'second question'), 0);
    expect(_count(prompt, 'first question'), 1);
    expect(_count(prompt, 'answer'), 1);
    expect(prompt.indexOf('first question'), lessThan(prompt.indexOf('edited question')));
  });

  test('regenerateLastResponse puts the last user turn in the prompt once', () async {
    final service = RecordingLLMService(tokens: const ['answer']);
    final manager = ModelManager.forTesting(createService: (_, __, ___) => service);
    await manager.loadModelForTesting(tier: ModelTier.standard);

    final provider = ChatProvider(storage: FakeStorageService(), modelManager: manager);

    await provider.sendMessage('only question');
    await provider.regenerateLastResponse();

    expect(service.prompts, hasLength(2));
    final prompt = service.prompts.last;

    expect(_count(prompt, 'only question'), 1);
  });
}
