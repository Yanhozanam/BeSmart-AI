import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_integrity.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;

import 'support/app_fakes.dart';

late Directory _tempDir;

Future<File> _modelFile(ModelTier tier) async =>
    File(await ModelConfig.modelPathForTier(tier));

Future<File> _markerFor(File model) async =>
    File(ModelIntegrity.markerPathFor(model.path));

Future<void> _install(ModelTier tier) async {
  final File model = await _modelFile(tier);
  await model.writeAsBytes(const <int>[1, 2, 3, 4]);
  await ModelIntegrity.writeMarker(
    model,
    tierName: tier.name,
    size: 4,
    sha256Hex: 'not-checked-by-delete',
  );
}

void main() {
  setUp(() async {
    _tempDir = await Directory.systemTemp.createTemp('besmartai_delete');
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

  test('a marker that cannot be removed is reported, never swallowed',
      () async {
    await _install(ModelTier.lite);
    final File model = await _modelFile(ModelTier.lite);
    final File marker = await _markerFor(model);
    final List<String> attempted = <String>[];

    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      deleteFile: (String path) async {
        attempted.add(path);
        if (path == marker.path) {
          throw FileSystemException('marker is locked', path);
        }
        await File(path).delete();
      },
    );

    await expectLater(
      manager.deleteModel(ModelTier.lite),
      throwsA(isA<ModelDeletionFailed>()),
    );

    expect(attempted.first, marker.path,
        reason: 'the marker must be removed before the model file, otherwise a '
            'same-size replacement would still be trusted');
    expect(await marker.exists(), isTrue,
        reason: 'the failed marker deletion must be visible to the caller');
    expect(await model.exists(), isFalse,
        reason: 'the model bytes should still be removed even if the marker '
            'cannot be');
  });

  test('a model file that cannot be removed is reported and the marker is gone',
      () async {
    await _install(ModelTier.lite);
    final File model = await _modelFile(ModelTier.lite);
    final File marker = await _markerFor(model);

    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      deleteFile: (String path) async {
        if (path == model.path) {
          throw FileSystemException('model is busy', path);
        }
        await File(path).delete();
      },
    );

    await expectLater(
      manager.deleteModel(ModelTier.lite),
      throwsA(isA<ModelDeletionFailed>()),
    );

    expect(await model.exists(), isTrue);
    expect(await marker.exists(), isFalse,
        reason: 'without its marker the leftover file can never be trusted');

    final bool trusted = await ModelIntegrity.isTrusted(
      model,
      tierName: ModelTier.lite.name,
      expectedSize: 4,
      expectedSha256: 'not-checked-by-delete',
    );
    expect(trusted, isFalse);
  });

  test('a clean delete removes the model, marker and partial and reports success',
      () async {
    await _install(ModelTier.lite);
    final File model = await _modelFile(ModelTier.lite);
    final File marker = await _markerFor(model);
    final File partial = File('${model.path}.part');
    await partial.writeAsBytes(const <int>[9, 9]);

    final manager = ModelManager.forTesting(skipModelVerification: true);
    await manager.deleteModel(ModelTier.lite);

    expect(await model.exists(), isFalse);
    expect(await marker.exists(), isFalse);
    expect(await partial.exists(), isFalse);
  });

  test('ModelService lets a deletion failure reach its caller', () async {
    await _install(ModelTier.standard);
    final File model = await _modelFile(ModelTier.standard);
    final File marker = await _markerFor(model);

    final manager = ModelManager.forTesting(
      skipModelVerification: true,
      deleteFile: (String path) async {
        if (path == marker.path) {
          throw FileSystemException('marker is locked', path);
        }
        await File(path).delete();
      },
    );
    final modelService = svc.ModelService(manager: manager);
    addTearDown(modelService.dispose);

    await expectLater(
      modelService.deleteModel(),
      throwsA(isA<ModelDeletionFailed>()),
    );
  });
}
