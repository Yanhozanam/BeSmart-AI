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

const int _fixtureSize = 1100000;
const int _resumeAt = 600000;

final Uint8List _fixture = Uint8List.fromList(
  List<int>.generate(_fixtureSize, (int i) => (i * 31 + 7) & 0xff),
);
final String _fixtureSha256 = sha256.convert(_fixture).toString();

ModelIntegrityConfig _tinyCatalog() => ModelIntegrityConfig(
      sizeForTier: (_) => _fixture.length,
      sha256ForTier: (_) => _fixtureSha256,
    );

ModelManager _managerWith(FakeHttpClient client) => ModelManager.forTesting(
      createService: (_, __, ___) =>
          RecordingLLMService(tokens: const <String>['ok']),
      httpClientFactory: () => client,
      integrity: _tinyCatalog(),
    );

Future<File> _modelFile() async =>
    File(await ModelConfig.modelPathForTier(ModelTier.lite));

Future<File> _partialFile() async =>
    File('${await ModelConfig.modelPathForTier(ModelTier.lite)}.part');

FakeHttpResponse _fullBody() => FakeHttpResponse(
      statusCode: 200,
      body: _fixture,
      headers: <String, String>{'content-length': '${_fixture.length}'},
    );

FakeHttpResponse _tail(int from, List<int> body, {bool withRange = true}) =>
    FakeHttpResponse(
      statusCode: 206,
      body: body,
      headers: <String, String>{
        'content-length': '${body.length}',
        if (withRange)
          'content-range':
              'bytes $from-${_fixture.length - 1}/${_fixture.length}',
      },
    );

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_resume');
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

  test('a 206 without Content-Range restarts instead of reporting corruption',
      () async {
    await (await _partialFile()).writeAsBytes(_fixture.sublist(0, _resumeAt));

    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      if (headers.value('range') != null) {
        return _tail(
          _resumeAt,
          _fixture.sublist(_resumeAt),
          withRange: false,
        );
      }
      return _fullBody();
    });
    final manager = _managerWith(client);

    await manager.downloadModel(tier: ModelTier.lite);

    expect(requests, 2,
        reason: 'the unusable 206 must be discarded and a clean full request '
            'issued');
    expect(manager.info.status, ModelStatus.ready,
        reason: 'the good prefix must not be reported as a checksum failure');
    expect(await (await _modelFile()).readAsBytes(), _fixture);
  });

  test('a 206 whose range starts somewhere else restarts from zero', () async {
    await (await _partialFile()).writeAsBytes(_fixture.sublist(0, _resumeAt));

    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      if (headers.value('range') != null) {
        // A server that echoes the whole file with the wrong range start.
        return _tail(0, _fixture);
      }
      return _fullBody();
    });
    final manager = _managerWith(client);

    await manager.downloadModel(tier: ModelTier.lite);

    expect(requests, 2);
    expect(manager.info.status, ModelStatus.ready);
    expect(await (await _modelFile()).readAsBytes(), _fixture);
  });

  test('a 200 that ignores Range replaces the prefix with the full body',
      () async {
    await (await _partialFile()).writeAsBytes(_fixture.sublist(0, _resumeAt));

    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      return _fullBody();
    });
    final manager = _managerWith(client);

    await manager.downloadModel(tier: ModelTier.lite);

    expect(requests, 1);
    expect(manager.info.status, ModelStatus.ready);
    expect(await (await _modelFile()).readAsBytes(), _fixture);
  });

  test('a partial 1 KB short is resumed, not renamed and rejected', () async {
    const int shortBy = 500;
    final int start = _fixture.length - shortBy;
    await (await _partialFile()).writeAsBytes(_fixture.sublist(0, start));

    var requests = 0;
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      requests++;
      if (headers.value('range') == 'bytes=$start-') {
        return _tail(start, _fixture.sublist(start));
      }
      return _fullBody();
    });
    final manager = _managerWith(client);

    await manager.downloadModel(tier: ModelTier.lite);

    expect(requests, 1);
    expect(manager.info.status, ModelStatus.ready);
    expect(await (await _modelFile()).readAsBytes(), _fixture);
  });

  test('a body 500 bytes short is incomplete, not corrupt', () async {
    await (await _partialFile()).writeAsBytes(_fixture.sublist(0, _resumeAt));

    final List<int> shortTail =
        _fixture.sublist(_resumeAt, _fixture.length - 500);
    final client = FakeHttpClient((Uri uri, HttpHeaders headers) async {
      return _tail(_resumeAt, shortTail);
    });
    final manager = _managerWith(client);

    await expectLater(
      manager.downloadModel(tier: ModelTier.lite),
      throwsA(isA<Exception>()),
    );

    expect(manager.info.status, isNot(ModelStatus.corrupted),
        reason: 'short bytes are incomplete, not a checksum failure');
    expect(manager.info.status, ModelStatus.error);
    expect(await (await _partialFile()).exists(), isTrue,
        reason: 'the prefix must survive so the next attempt can resume');
    expect(await (await _modelFile()).exists(), isFalse);
  });
}
