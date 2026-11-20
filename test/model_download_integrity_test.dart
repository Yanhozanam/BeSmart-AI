import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';
import 'support/fake_http.dart';

late Directory _tempDir;

/// Above the download path's 1 MB sanity floor, small enough to hash quickly.
const int _fixtureSize = 1000100;
final Uint8List _fixture = Uint8List.fromList(
  List<int>.generate(_fixtureSize, (int i) => (i * 31 + 7) & 0xff),
);
final String _fixtureSha256 = sha256.convert(_fixture).toString();

ModelIntegrityConfig _tinyCatalog() => ModelIntegrityConfig(
      sizeForTier: (_) => _fixture.length,
      sha256ForTier: (_) => _fixtureSha256,
    );

ModelManager _managerWith(
  FakeHttpClient client, {
  RecordingLLMService? service,
}) =>
    ModelManager.forTesting(
      createService: (_, __, ___) =>
          service ?? RecordingLLMService(tokens: const <String>['ok']),
      httpClientFactory: () => client,
      integrity: _tinyCatalog(),
    );

FakeHttpClient _serving(List<int> body, {int? declaredLength}) {
  return FakeHttpClient((Uri uri, HttpHeaders headers) async {
    return FakeHttpResponse(
      statusCode: 200,
      body: body,
      headers: <String, String>{
        'content-length': '${declaredLength ?? body.length}',
      },
    );
  });
}

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_integrity');
    PathProviderPlatform.instance = FakePathProvider(_tempDir.path);
  });

  tearDown(() async {
    try {
      if (await _tempDir.exists()) {
        await _tempDir.delete(recursive: true);
      }
    } on FileSystemException {
      // Windows may hold a handle briefly; harmless for a temp dir.
    }
  });

  test('a correct download is verified, marked and then loaded', () async {
    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(_serving(_fixture), service: service);

    await manager.downloadModel(tier: ModelTier.lite);

    expect(service.initializeCalls, 1);
    expect(manager.info.status, ModelStatus.ready);

    final File modelFile = File(await ModelConfig.modelPathForTier(ModelTier.lite));
    expect(await modelFile.exists(), isTrue);

    final File marker =
        File(ModelIntegrity.markerPathFor(modelFile.path));
    expect(await marker.exists(), isTrue);
    final Map<String, dynamic> data = jsonDecode(await marker.readAsString())
        as Map<String, dynamic>;
    expect(data['tier'], 'lite');
    expect(data['size'], _fixture.length);
    expect(data['sha256'], _fixtureSha256);
    expect(DateTime.tryParse(data['verifiedAt'] as String), isNotNull);
  });

  test('one flipped byte is rejected, deleted and never loaded', () async {
    final Uint8List corrupt = Uint8List.fromList(_fixture);
    corrupt[corrupt.length ~/ 2] ^= 0xff;

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(_serving(corrupt), service: service);

    await manager.downloadModel(tier: ModelTier.lite);

    final File modelFile = File(await ModelConfig.modelPathForTier(ModelTier.lite));
    expect(manager.info.status, ModelStatus.corrupted);
    expect(manager.info.error, contains('checksum'));
    expect(await modelFile.exists(), isFalse,
        reason: 'a file that failed its checksum must not be kept');
    expect(
      await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
      isFalse,
    );
    expect(service.initializeCalls, 0, reason: 'corrupt bytes must not load');
  });

  test('a truncated download fails before verification and is not loaded',
      () async {
    final List<int> short = _fixture.sublist(0, _fixture.length - 4096);
    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(
      _serving(short, declaredLength: _fixture.length),
      service: service,
    );

    await expectLater(
      manager.downloadModel(tier: ModelTier.lite),
      throwsA(isA<Exception>()),
    );

    final File modelFile = File(await ModelConfig.modelPathForTier(ModelTier.lite));
    expect(manager.info.status, ModelStatus.error);
    expect(await modelFile.exists(), isFalse);
    expect(
      await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
      isFalse,
    );
    expect(service.initializeCalls, 0);
  });

  test('chunked hashing matches a one-shot hash of the same bytes', () async {
    final File file = File('${_tempDir.path}/fixture.bin');
    await file.writeAsBytes(_fixture);

    final String chunked = await ModelIntegrity.hashFile(file);

    expect(chunked, sha256.convert(_fixture).toString());
    expect(chunked, _fixtureSha256);
  });

  group('resumed downloads are verified in full', () {
    Future<File> partialFile(ModelTier tier) async =>
        File('${await ModelConfig.modelPathForTier(tier)}.part');

    FakeHttpClient resumingFrom(int resumeAt, List<int> tail,
        {required void Function(String?) onRange}) {
      return FakeHttpClient((Uri uri, HttpHeaders headers) async {
        onRange(headers.value('range'));
        return FakeHttpResponse(
          statusCode: 206,
          body: tail,
          headers: <String, String>{
            'content-length': '${tail.length}',
            'content-range':
                'bytes $resumeAt-${_fixture.length - 1}/${_fixture.length}',
          },
        );
      });
    }

    test('a corrupt tail is rejected after a resumed download', () async {
      const int resumeAt = 600000;
      final File partial = await partialFile(ModelTier.lite);
      await partial.writeAsBytes(_fixture.sublist(0, resumeAt));

      final Uint8List tail = Uint8List.fromList(_fixture.sublist(resumeAt));
      tail[tail.length - 1] ^= 0xff;

      String? range;
      final service = RecordingLLMService(tokens: const <String>['ok']);
      final manager = _managerWith(
        resumingFrom(resumeAt, tail, onRange: (String? value) => range = value),
        service: service,
      );

      await manager.downloadModel(tier: ModelTier.lite);

      expect(range, 'bytes=$resumeAt-',
          reason: 'the partial prefix must be kept and the rest requested');
      expect(manager.info.status, ModelStatus.corrupted,
          reason: 'the prefix was written earlier; the whole file still needs '
              'to match the catalog digest');
      final File modelFile =
          File(await ModelConfig.modelPathForTier(ModelTier.lite));
      expect(await modelFile.exists(), isFalse);
      expect(service.initializeCalls, 0);
    });

    test('a good resumed download is hashed, marked and loaded', () async {
      const int resumeAt = 600000;
      final File partial = await partialFile(ModelTier.lite);
      await partial.writeAsBytes(_fixture.sublist(0, resumeAt));

      String? range;
      final service = RecordingLLMService(tokens: const <String>['ok']);
      final manager = _managerWith(
        resumingFrom(resumeAt, _fixture.sublist(resumeAt),
            onRange: (String? value) => range = value),
        service: service,
      );

      await manager.downloadModel(tier: ModelTier.lite);

      expect(range, 'bytes=$resumeAt-');
      expect(manager.info.status, ModelStatus.ready);
      expect(service.initializeCalls, 1);
      final File modelFile =
          File(await ModelConfig.modelPathForTier(ModelTier.lite));
      expect(await modelFile.readAsBytes(), _fixture);
      expect(
        await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
        isTrue,
        reason: 'a resumed download must be verified just like a fresh one',
      );
    });

    test('a complete partial with a corrupt byte is rejected, not loaded',
        () async {
      final File partial = await partialFile(ModelTier.lite);
      final Uint8List corrupt = Uint8List.fromList(_fixture);
      corrupt[corrupt.length ~/ 2] ^= 0xff;
      await partial.writeAsBytes(corrupt);

      final service = RecordingLLMService(tokens: const <String>['ok']);
      final manager = _managerWith(
        FakeHttpClient((Uri uri, HttpHeaders headers) async {
          throw StateError('a complete partial must not use the network');
        }),
        service: service,
      );

      await manager.downloadModel(tier: ModelTier.lite);

      expect(manager.info.status, ModelStatus.corrupted);
      expect(service.initializeCalls, 0);
      final File modelFile =
          File(await ModelConfig.modelPathForTier(ModelTier.lite));
      expect(await modelFile.exists(), isFalse);
      expect(await partial.exists(), isFalse);
    });

    test('a complete partial with good bytes is verified before loading',
        () async {
      final File partial = await partialFile(ModelTier.lite);
      await partial.writeAsBytes(_fixture);

      final service = RecordingLLMService(tokens: const <String>['ok']);
      final manager = _managerWith(
        FakeHttpClient((Uri uri, HttpHeaders headers) async {
          throw StateError('a complete partial must not use the network');
        }),
        service: service,
      );

      await manager.downloadModel(tier: ModelTier.lite);

      expect(manager.info.status, ModelStatus.ready);
      expect(service.initializeCalls, 1);
      final File modelFile =
          File(await ModelConfig.modelPathForTier(ModelTier.lite));
      expect(
        await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
        isTrue,
      );
    });
  });
}
