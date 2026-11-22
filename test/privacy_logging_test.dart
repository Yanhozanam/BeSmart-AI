import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/utils/debug_logger.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;
late DebugPrintCallback _originalDebugPrint;
late List<String> _printed;

void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_privacy_log');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
  });

  setUp(() {
    _printed = <String>[];
    _originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) _printed.add(message);
    };
  });

  tearDown(() {
    debugPrint = _originalDebugPrint;
    debugLoggingEnabledOverride = null;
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

  test('a send prints no prompt when the debug gate is off, and does when on',
      () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) =>
          RecordingLLMService(tokens: <String>[tier.name]),
    );
    await manager.loadModelForTesting(tier: ModelTier.lite);
    await pumpAsync();

    final chat = ChatProvider(
      storage: FakeStorageService(),
      modelManager: manager,
    );
    addTearDown(chat.dispose);

    debugLoggingEnabledOverride = false;
    await chat.sendMessage('secret question');

    expect(
      _printed.where((String line) => line.contains('secret question')),
      isEmpty,
      reason: 'a release build must not print the user prompt',
    );

    debugLoggingEnabledOverride = true;
    await chat.sendMessage('visible question');

    expect(
      _printed.any((String line) => line.contains('visible question')),
      isTrue,
      reason: 'debug builds keep the diagnostic output',
    );
  });

  test('model paths are gated by the same flag', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ModelTier tier) =>
          RecordingLLMService(tokens: <String>[tier.name]),
    );

    debugLoggingEnabledOverride = false;
    await manager.initialize(tier: ModelTier.lite);
    expect(
      _printed.where((String line) => line.contains('qwen2.5')),
      isEmpty,
      reason: 'the installed model path must not reach a release log',
    );

    debugLoggingEnabledOverride = true;
    await manager.initialize(tier: ModelTier.standard);
    expect(
      _printed.any((String line) => line.contains('gemma-2')),
      isTrue,
      reason: 'debug builds still show the path they are loading',
    );
  });
}
