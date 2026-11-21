import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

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

/// One response body per request, held open until [gate] completes so two
/// callers really overlap instead of running one after the other.
Stream<List<int>> _gatedBody(Completer<void> gate) async* {
  await gate.future;
  yield _fixture;
}

/// Runs [future] to completion without letting an expected failure abort the
/// assertions that follow.
Future<void> _settle(Future<void> future) =>
    future.then<void>((_) {}, onError: (Object _) {});

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_dl_concurrent');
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

  test('two concurrent manager downloads start exactly one transfer', () async {
    final gate = Completer<void>();
    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      return FakeHttpResponse(
        statusCode: 200,
        body: const <int>[],
        bodyStream: _gatedBody(gate),
        headers: <String, String>{'content-length': '${_fixture.length}'},
      );
    });
    final service = RecordingLLMService(tokens: const <String>['ok']);
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => service,
      httpClientFactory: () => client,
      integrity: _tinyCatalog(),
    );

    final first = manager.downloadModel(tier: ModelTier.lite);
    final second = manager.downloadModel(tier: ModelTier.lite);
    await pumpAsync();
    gate.complete();
    await Future.wait<void>(<Future<void>>[_settle(first), _settle(second)]);

    expect(requests, 1,
        reason: 'the second call must join the running download, not open a '
            'second writer on the same .part file');
    expect(manager.info.status, ModelStatus.ready);

    final File modelFile =
        File(await ModelConfig.modelPathForTier(ModelTier.lite));
    expect(await modelFile.readAsBytes(), _fixture);
    expect(
      await File(ModelIntegrity.markerPathFor(modelFile.path)).exists(),
      isTrue,
      reason: 'the one completed download must still be verified and marked',
    );
    expect(service.initializeCalls, 1);
  });

  test('two concurrent service downloads start exactly one transfer', () async {
    final gate = Completer<void>();
    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      return FakeHttpResponse(
        statusCode: 200,
        body: const <int>[],
        bodyStream: _gatedBody(gate),
        headers: <String, String>{'content-length': '${_fixture.length}'},
      );
    });
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const <String>['ok']),
      httpClientFactory: () => client,
      integrity: _tinyCatalog(),
    );
    final modelService = svc.ModelService(manager: manager);
    addTearDown(modelService.dispose);

    final first = modelService.downloadCurrentTier();
    final second = modelService.downloadCurrentTier();
    await pumpAsync();
    gate.complete();
    await Future.wait<void>(<Future<void>>[_settle(first), _settle(second)]);
    await pumpAsync();

    expect(requests, 1,
        reason: 'the Settings and Download screen entry points both call '
            'through this method');
    expect(modelService.currentModel.status, svc.ModelStatus.ready);
  });
}
