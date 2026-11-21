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

Future<File> _modelFile() async =>
    File(await ModelConfig.modelPathForTier(ModelTier.standard));

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_verify_io');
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

  test('a file removed during hashing ends in a clear failure, not unverified',
      () async {
    final File modelFile = await _modelFile();
    await modelFile.writeAsBytes(_fixture);

    final manager = ModelManager.forTesting(
      integrity: _tinyCatalog(),
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const <String>['ok']),
      hashFile: (
        File file, {
        void Function(int bytesHashed)? onProgress,
        bool Function()? shouldCancel,
      }) async {
        onProgress?.call(_fixture.length ~/ 2);
        await file.delete();
        throw const FileSystemException('the file disappeared during hashing');
      },
    );

    final bool verified =
        await manager.verifyExistingModel(tier: ModelTier.standard);

    expect(verified, isFalse);
    expect(manager.info.status, ModelStatus.error,
        reason: 'a read failure is not a cancellation and not a stale '
            'unverified state');
    expect(manager.info.progress, 0.0);
    expect(manager.info.errorMessage, contains('disappeared'));
    expect(await modelFile.exists(), isFalse);
  });

  test('a read error leaves the file alone and reports the real reason',
      () async {
    final File modelFile = await _modelFile();
    await modelFile.writeAsBytes(_fixture);

    final manager = ModelManager.forTesting(
      integrity: _tinyCatalog(),
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const <String>['ok']),
      hashFile: (
        File file, {
        void Function(int bytesHashed)? onProgress,
        bool Function()? shouldCancel,
      }) async {
        onProgress?.call(_fixture.length);
        throw const FileSystemException('input/output error while hashing');
      },
    );

    final bool verified =
        await manager.verifyExistingModel(tier: ModelTier.standard);

    expect(verified, isFalse);
    expect(manager.info.status, ModelStatus.error);
    expect(manager.info.status, isNot(ModelStatus.loadFailed),
        reason: 'loadFailed drives the "not enough memory" message');
    expect(manager.info.errorMessage, contains('input/output error'));
    expect(manager.info.progress, 0.0);
    expect(await modelFile.exists(), isTrue,
        reason: 'an I/O error is not a corruption finding; the bytes stay');
    expect(
      await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
      isFalse,
    );
  });
}
