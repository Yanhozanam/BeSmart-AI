import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';

/// Without a loaded model the app must report that nothing is loaded. A canned
/// "helpful assistant" answer would look like real inference to the student.
void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_no_mock');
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

  test('a fresh manager refuses to generate instead of answering', () async {
    final manager = ModelManager.forTesting(skipModelVerification: true);

    await expectLater(
      manager.generateStream('What is photosynthesis?').toList(),
      throwsA(isA<StateError>()),
    );
  });

  test('a failed first load does not fall back to a canned answer', () async {
    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      createService: (_, __, ___) => RecordingLLMService(
        initializeError: StateError('weights unreadable'),
      ),
    );

    await expectLater(
      manager.loadModelForTesting(tier: ModelTier.lite),
      throwsA(isA<StateError>()),
    );
    expect(manager.isReady, isFalse);

    await expectLater(
      manager.generateStream('What is photosynthesis?').toList(),
      throwsA(isA<StateError>()),
      reason: 'a failed load must leave no service that can invent text',
    );
  });

  test('no production source declares a mock model service', () {
    final offenders = <String>[];
    final mockClass = RegExp(r'\bMock\w*(?:LLM|Model)\w*Service\b');

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/l10n/')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final trimmed = lines[i].trimLeft();
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
        if (mockClass.hasMatch(lines[i])) {
          offenders.add('$path:${i + 1} ${lines[i].trim()}');
        }
      }
    }

    expect(offenders, isEmpty,
        reason: 'a mock model service on the production path can answer the '
            'student with text that no model produced:\n${offenders.join('\n')}');
  });
}
