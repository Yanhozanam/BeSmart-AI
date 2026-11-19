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

ModelManager _managerWith({
  RecordingLLMService? service,
  FakeHttpClient? client,
}) =>
    ModelManager.forTesting(
      createService: (_, __, ___) =>
          service ?? RecordingLLMService(tokens: const <String>['ok']),
      httpClientFactory:
          client == null ? null : () => client,
      integrity: _tinyCatalog(),
    );

Future<File> _standardModelFile() async =>
    File(await ModelConfig.modelPathForTier(ModelTier.standard));

/// Same size as the fixture but different bytes: if startup re-hashed it, the
/// digest would not match the catalog.
Future<File> _writeSameSizeDifferentBytes() async {
  final File file = await _standardModelFile();
  await file.writeAsBytes(Uint8List(_fixture.length));
  return file;
}

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_startup_trust');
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

  test('startup trusts an exact-size file with a matching marker, no re-hash',
      () async {
    final File file = await _writeSameSizeDifferentBytes();
    await ModelIntegrity.writeMarker(
      file,
      tierName: ModelTier.standard.name,
      size: _fixture.length,
      sha256Hex: _fixtureSha256,
    );

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(service: service);

    await manager.initialize(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.ready,
        reason: 'a marker plus the exact size is the whole startup rule; '
            'hashing 1.7 GB on every launch is not acceptable');
    expect(service.initializeCalls, 1);
  });

  test('an exact-size file without a marker is reported, never loaded',
      () async {
    await _writeSameSizeDifferentBytes();

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(service: service);

    await manager.initialize(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.unverified);
    expect(manager.info.status, isNot(ModelStatus.missing),
        reason: 'a file is installed; only its trust is missing');
    expect(manager.info.error, contains('verification record'));
    expect(service.initializeCalls, 0);
  });

  test('a marker does not make a wrong-size file trusted', () async {
    final File file = await _standardModelFile();
    await file.writeAsBytes(_fixture.sublist(0, _fixture.length - 4096));
    await ModelIntegrity.writeMarker(
      file,
      tierName: ModelTier.standard.name,
      size: _fixture.length,
      sha256Hex: _fixtureSha256,
    );

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(service: service);

    await manager.initialize(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.unverified);
    expect(manager.info.error, contains('bytes'));
    expect(service.initializeCalls, 0);
  });

  test('a marker for a different digest is not trusted', () async {
    final File file = await _writeSameSizeDifferentBytes();
    await ModelIntegrity.writeMarker(
      file,
      tierName: ModelTier.standard.name,
      size: _fixture.length,
      sha256Hex: 'f' * 64,
    );

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(service: service);

    await manager.initialize(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.unverified);
    expect(manager.info.error, contains('does not match'));
    expect(service.initializeCalls, 0);
  });

  test('a trusted existing file is loaded without touching the network',
      () async {
    final File file = await _writeSameSizeDifferentBytes();
    await ModelIntegrity.writeMarker(
      file,
      tierName: ModelTier.standard.name,
      size: _fixture.length,
      sha256Hex: _fixtureSha256,
    );

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(
      service: service,
      client: FakeHttpClient((Uri uri, HttpHeaders headers) async {
        throw StateError('network must not be used for a trusted file');
      }),
    );

    await manager.downloadModel(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.ready);
    expect(service.initializeCalls, 1);
  });

  test('an untrusted existing file is replaced by a fresh download', () async {
    final File file = await _writeSameSizeDifferentBytes();

    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = _managerWith(
      service: service,
      client: FakeHttpClient((Uri uri, HttpHeaders headers) async {
        return FakeHttpResponse(
          statusCode: 200,
          body: _fixture,
          headers: <String, String>{
            'content-length': '${_fixture.length}',
          },
        );
      }),
    );

    await manager.downloadModel(tier: ModelTier.standard);

    expect(manager.info.status, ModelStatus.ready);
    expect(service.initializeCalls, 1);
    expect(await file.readAsBytes(), _fixture,
        reason: 'the untrusted bytes must be replaced, not loaded');
    expect(
      await File(ModelIntegrity.markerPathFor(file.path)).exists(),
      isTrue,
    );
  });
}
