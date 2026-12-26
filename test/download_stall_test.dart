import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';
import 'support/fake_http.dart';

/// A server that sends a few bytes and then goes silent for ever.
ModelManager _stalledManager(StreamController<List<int>> body) {
  body.add(List<int>.filled(10, 1));
  return ModelManager.forTesting(
    createService: (_, __, ___) => RecordingLLMService(tokens: const ['ok']),
    httpClientFactory: () => FakeHttpClient(
      (uri, headers) async => FakeHttpResponse(
        statusCode: 200,
        body: const [],
        bodyStream: body.stream,
        headers: const {'content-length': '1000'},
      ),
    ),
    integrity: ModelIntegrityConfig(
      sizeForTier: (_) => 1000,
      sha256ForTier: (_) => 'unused',
    ),
  );
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_stall');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Harmless for a temp dir.
    }
  });

  test('Cancel ends a download whose server went silent', () async {
    final body = StreamController<List<int>>();
    final manager = _stalledManager(body);
    final download = manager.downloadModel(tier: ModelTier.lite);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    await manager.cancelDownload();
    await download.timeout(const Duration(seconds: 5));

    expect(manager.info.status, ModelStatus.missing);
  });

  test('a silent server ends in an error instead of waiting for ever',
      () async {
    final body = StreamController<List<int>>();
    final manager = _stalledManager(body)
      ..downloadIdleTimeout = const Duration(milliseconds: 200);

    await expectLater(
      manager
          .downloadModel(tier: ModelTier.lite)
          .timeout(const Duration(seconds: 5), onTimeout: () {
        fail('the download is still waiting');
      }),
      throwsA(isA<TimeoutException>()),
    );
    expect(manager.info.status, ModelStatus.error);
  });
}
