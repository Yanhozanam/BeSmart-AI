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

Future<File> _standardModelFile() async =>
    File(await ModelConfig.modelPathForTier(ModelTier.standard));

Future<File> _markerFor(File modelFile) async =>
    File(ModelIntegrity.markerPathFor(modelFile.path));

/// Fails the test if verification touches the network.
FakeHttpClient _noNetwork() => FakeHttpClient(
      (Uri uri, HttpHeaders headers) async {
        throw StateError('verification must never use the network');
      },
    );

ModelManager _managerWith({
  required FakeHttpClient client,
  RecordingLLMService? service,
}) =>
    ModelManager.forTesting(
      createService: (_, __, ___) =>
          service ?? RecordingLLMService(tokens: const <String>['ok']),
      httpClientFactory: () => client,
      integrity: _tinyCatalog(),
    );

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_verify_existing');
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

  test('an exact-size unmarked file can be verified into a marked, loaded model',
      () async {
    final File modelFile = await _standardModelFile();
    await modelFile.writeAsBytes(_fixture);

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(client: _noNetwork(), service: service);

    expect(await manager.canVerifyModel(ModelTier.standard), isTrue);

    final List<int> progress = <int>[];
    final bool verified = await manager.verifyExistingModel(
      tier: ModelTier.standard,
      onProgress: (int bytesHashed, int total) {
        expect(total, _fixture.length);
        progress.add(bytesHashed);
      },
    );

    expect(verified, isTrue);
    expect(manager.info.status, ModelStatus.ready);
    expect(service.initializeCalls, 1);
    expect(await modelFile.readAsBytes(), _fixture,
        reason: 'verification must not rewrite the file');
    expect(progress, isNotEmpty);
    expect(progress.last, _fixture.length,
        reason: 'the UI needs the number of bytes hashed');

    final File marker = await _markerFor(modelFile);
    expect(await marker.exists(), isTrue);
    final Map<String, dynamic> data =
        jsonDecode(await marker.readAsString()) as Map<String, dynamic>;
    expect(data['tier'], ModelTier.standard.name);
    expect(data['size'], _fixture.length);
    expect(data['sha256'], _fixtureSha256);
  });

  test('one flipped byte in an unmarked file deletes it and reports corrupted',
      () async {
    final Uint8List corrupt = Uint8List.fromList(_fixture);
    corrupt[corrupt.length ~/ 2] ^= 0xff;
    final File modelFile = await _standardModelFile();
    await modelFile.writeAsBytes(corrupt);

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(client: _noNetwork(), service: service);

    expect(await manager.canVerifyModel(ModelTier.standard), isTrue);

    final bool verified =
        await manager.verifyExistingModel(tier: ModelTier.standard);

    expect(verified, isFalse);
    expect(manager.info.status, ModelStatus.corrupted);
    expect(manager.info.error, contains('checksum'));
    expect(await modelFile.exists(), isFalse,
        reason: 'bytes that fail the catalog digest must never be loaded');
    expect(await (await _markerFor(modelFile)).exists(), isFalse);
    expect(service.initializeCalls, 0);
  });

  test('a wrong-size file is not offered verification and is left alone',
      () async {
    final File modelFile = await _standardModelFile();
    await modelFile.writeAsBytes(_fixture.sublist(0, _fixture.length - 4096));

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(client: _noNetwork(), service: service);

    expect(await manager.canVerifyModel(ModelTier.standard), isFalse);

    final bool verified =
        await manager.verifyExistingModel(tier: ModelTier.standard);

    expect(verified, isFalse);
    expect(await modelFile.exists(), isTrue);
    expect(await (await _markerFor(modelFile)).exists(), isFalse);
    expect(service.initializeCalls, 0);
  });

  test('cancelling half-way leaves the file untouched and writes no marker',
      () async {
    final File modelFile = await _standardModelFile();
    await modelFile.writeAsBytes(_fixture);

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(client: _noNetwork(), service: service);

    final bool verified = await manager.verifyExistingModel(
      tier: ModelTier.standard,
      onProgress: (int bytesHashed, int total) {
        if (bytesHashed < total) {
          manager.cancelVerification();
        }
      },
    );

    expect(verified, isFalse);
    expect(manager.info.status, ModelStatus.unverified,
        reason: 'a cancelled verification is not a corruption finding');
    expect(await modelFile.exists(), isTrue);
    expect(await modelFile.readAsBytes(), _fixture);
    expect(await (await _markerFor(modelFile)).exists(), isFalse);
    expect(service.initializeCalls, 0);
  });

  test('verification never creates an HTTP client or reads the network',
      () async {
    final File modelFile = await _standardModelFile();
    await modelFile.writeAsBytes(_fixture);

    int httpClientCalls = 0;
    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => service,
      httpClientFactory: () {
        httpClientCalls++;
        return _noNetwork();
      },
      integrity: _tinyCatalog(),
    );

    await manager.verifyExistingModel(tier: ModelTier.standard);

    expect(httpClientCalls, 0);
    expect(manager.info.status, ModelStatus.ready);
    expect(service.initializeCalls, 1);
  });
}
