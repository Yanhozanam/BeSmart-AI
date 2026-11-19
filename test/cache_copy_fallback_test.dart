import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/llm_service.dart';

import 'support/app_fakes.dart';

late Directory _tempDir;
late File _modelFile;

/// The cache-copy fallback is a last resort: it must never run in a loop, must
/// respect free space, and must not leave a copy behind.
void main() {
  setUpAll(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_cachecopy');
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

  setUp(() async {
    RealLLMService.resetCacheCopyAttemptsForTesting();
    // A fresh source name per test keeps the static copy guard honest.
    _modelFile = File('${_tempDir.path}/source-${DateTime.now().microsecondsSinceEpoch}.gguf');
    await _modelFile.writeAsBytes(List<int>.filled(1024, 7));
  });

  test('no copy is made when free space is below size plus the margin',
      () async {
    final int required = await _modelFile.length() +
        RealLLMService.fallbackSpaceMarginBytes;
    final List<String> loaded = <String>[];
    final Set<String> before =
        _tempDir.listSync().map((FileSystemEntity e) => e.path).toSet();

    final RealLLMService service = RealLLMService(
      modelPath: _modelFile.path,
      tier: ModelTier.lite,
      freeSpaceProbe: (_) async => required - 1,
      backendLoader: (String path) async {
        loaded.add(path);
        throw StateError('backend refused $path');
      },
    );

    await expectLater(
      service.initialize(),
      throwsA(
        isA<Exception>().having(
          (Exception e) => e.toString(),
          'message',
          contains('space'),
        ),
      ),
    );

    expect(loaded, <String>[_modelFile.path],
        reason: 'the fallback must not even be attempted');
    final Set<String> after =
        _tempDir.listSync().map((FileSystemEntity e) => e.path).toSet();
    expect(after.difference(before), isEmpty,
        reason: 'a refused copy must not create a file');
    expect(await _modelFile.exists(), isTrue);
  });

  test('the copy is deleted when loading it fails', () async {
    final List<String> loaded = <String>[];
    final RealLLMService service = RealLLMService(
      modelPath: _modelFile.path,
      tier: ModelTier.lite,
      freeSpaceProbe: (_) async => 1 << 40,
      backendLoader: (String path) async {
        loaded.add(path);
        throw StateError('backend refused $path');
      },
    );

    await expectLater(service.initialize(), throwsA(isA<Exception>()));

    expect(loaded, hasLength(2));
    final String fallbackPath = loaded.last;
    expect(fallbackPath, isNot(_modelFile.path));
    expect(await File(fallbackPath).exists(), isFalse,
        reason: 'a failed fallback load must not leave the copy behind');
    expect(await _modelFile.exists(), isTrue,
        reason: 'the installed model is never deleted');
  });

  test('the copy is deleted after a successful load', () async {
    String? fallbackPath;
    final RealLLMService service = RealLLMService(
      modelPath: _modelFile.path,
      tier: ModelTier.lite,
      freeSpaceProbe: (_) async => 1 << 40,
      backendLoader: (String path) async {
        if (path == _modelFile.path) {
          throw StateError('original path unreadable');
        }
        fallbackPath = path;
      },
    );

    await service.initialize();

    expect(fallbackPath, isNotNull);
    expect(await File(fallbackPath!).exists(), isFalse,
        reason: 'the temporary copy is removed once the backend is up');
    expect(await _modelFile.exists(), isTrue);
  });

  test('the copy name is scoped to the tier', () async {
    final List<String> loaded = <String>[];
    final RealLLMService service = RealLLMService(
      modelPath: _modelFile.path,
      tier: ModelTier.lite,
      freeSpaceProbe: (_) async => 1 << 40,
      backendLoader: (String path) async {
        loaded.add(path);
        if (path == _modelFile.path) throw StateError('original unreadable');
      },
    );

    await service.initialize();

    expect(loaded.last, contains('lite'));
    expect(loaded.last, endsWith('besmartai-fallback-lite.gguf'));
  });

  test('the copy is attempted at most once across repeated loads', () async {
    final List<String> fallbacks = <String>[];
    final RealLLMService service = RealLLMService(
      modelPath: _modelFile.path,
      tier: ModelTier.lite,
      freeSpaceProbe: (_) async => 1 << 40,
      backendLoader: (String path) async {
        if (path != _modelFile.path) fallbacks.add(path);
        throw StateError('backend refused $path');
      },
    );

    await expectLater(service.initialize(), throwsA(isA<Exception>()));
    await expectLater(service.initialize(), throwsA(isA<Exception>()));

    expect(fallbacks, hasLength(1),
        reason: 'a second huge copy must never be attempted');
  });
}
