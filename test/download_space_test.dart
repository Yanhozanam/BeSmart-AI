import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';

import 'support/app_fakes.dart';
import 'support/fake_http.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('besmartai_space');
    PathProviderPlatform.instance = FakePathProvider(tempDir.path);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // Harmless for a temp dir.
    }
  });

  test('too little free space stops the download before it starts', () async {
    var requests = 0;
    final manager = ModelManager.forTesting(
      createService: (_, __, ___) => RecordingLLMService(tokens: const ['ok']),
      freeBytes: (_) async => 1024,
      httpClientFactory: () => FakeHttpClient((uri, headers) async {
        requests++;
        return FakeHttpResponse(
          statusCode: 200,
          body: List<int>.filled(1000, 1),
          headers: const {'content-length': '1000'},
        );
      }),
      integrity: ModelIntegrityConfig(
        sizeForTier: (_) => 1000,
        sha256ForTier: (_) => 'unused',
      ),
    );

    await expectLater(
      manager.downloadModel(tier: ModelTier.lite),
      throwsA(anything),
    );
    expect(requests, 0);
    expect(manager.info.errorMessage, contains('low_storage'));
  });
}
