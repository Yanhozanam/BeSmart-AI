import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../config/model_config.dart';
import 'device_info.dart';
import 'llm_service.dart';

enum ModelStatus { unavailable, downloading, ready, error }

class ModelInfo {
  final ModelStatus status;
  final String displayName;
  final double progress;
  final String? errorMessage;
  final ModelTier tier;

  const ModelInfo({
    this.status = ModelStatus.unavailable,
    this.displayName = '',
    this.progress = 0.0,
    this.errorMessage,
    this.tier = ModelTier.standard,
  });

  bool get isReady => status == ModelStatus.ready;

  ModelInfo copyWith({
    ModelStatus? status,
    String? displayName,
    double? progress,
    String? errorMessage,
    ModelTier? tier,
  }) {
    return ModelInfo(
      status: status ?? this.status,
      displayName: displayName ?? this.displayName,
      progress: progress ?? this.progress,
      errorMessage: errorMessage ?? this.errorMessage,
      tier: tier ?? this.tier,
    );
  }
}

class ModelManager {
  static final ModelManager _instance = ModelManager._internal();
  factory ModelManager() => _instance;
  ModelManager._internal();

  final StreamController<ModelInfo> _statusController =
      StreamController<ModelInfo>.broadcast();

  LLMService _service = MockLLMService();
  ModelInfo _info = const ModelInfo();
  String _modelDirPath = '';
  bool _downloadCanceled = false;
  ModelTier? _loadedTier;

  Stream<ModelInfo> get statusStream => _statusController.stream;
  ModelInfo get info => _info;
  bool get isReady => _info.isReady;

  String get _appModelPath => '$_modelDirPath/${ModelConfig.fileNameForTier(_info.tier)}';
  String get _partialModelPath => '$_modelDirPath/${ModelConfig.fileNameForTier(_info.tier)}.part';

  Future<void> initialize({ModelTier tier = ModelTier.standard}) async {
    _modelDirPath = await ModelConfig.modelDirectory;
    _info = _info.copyWith(tier: tier);

    debugPrint('[ModelManager] Model path: $_appModelPath');
    final modelFile = File(_appModelPath);
    debugPrint('[ModelManager] File exists: ${await modelFile.exists()}');
    if (await modelFile.exists()) {
      debugPrint('[ModelManager] File size: ${await modelFile.length()} bytes');
      debugPrint('[ModelManager] Expected size: ${ModelConfig.expectedSizeBytesForTier(tier)} bytes');
    } else {
      debugPrint('[ModelManager] Model file not found at $_appModelPath');
    }

    if (await _verifyModel(tier)) {
      try {
        await _loadModel(tier: tier);
        _loadedTier = tier;
      } catch (e) {
        debugPrint('[ModelManager] Model load failed during init: $e');
      }
    } else if (await _verifyModel(ModelTier.lite)) {
      try {
        await _loadModel(tier: ModelTier.lite);
        _loadedTier = ModelTier.lite;
      } catch (e) {
        debugPrint('[ModelManager] Lite model load failed during init: $e');
      }
    } else {
      _updateStatus(ModelInfo(
        status: ModelStatus.unavailable,
        tier: tier,
      ));
    }
  }

  Future<bool> _verifyModel(ModelTier tier) async {
    final modelPath = await ModelConfig.modelPathForTier(tier);
    final modelFile = File(modelPath);
    if (!await modelFile.exists()) return false;
    try {
      final size = await modelFile.length();
      return size == ModelConfig.expectedSizeBytesForTier(tier);
    } catch (_) {
      return false;
    }
  }

  Future<void> downloadModel({
    void Function(double progress, int received, int total)? onProgress,
    ModelTier tier = ModelTier.standard,
  }) async {
    _downloadCanceled = false;
    _info = _info.copyWith(tier: tier);
    _updateStatus(ModelInfo(
      status: ModelStatus.downloading,
      displayName: ModelConfig.modelNameForTier(tier),
      progress: 0.0,
      tier: tier,
    ));

    try {
      final modelPath = await ModelConfig.modelPathForTier(tier);
      final modelFile = File(modelPath);
      if (await modelFile.exists()) {
        final size = await modelFile.length();
        if (size == ModelConfig.expectedSizeBytesForTier(tier)) {
          await _loadModel(tier: tier);
          return;
        }
        await modelFile.delete();
      }

      final partialPath = modelPath + '.part';
      final partialFile = File(partialPath);
      int startByte = 0;
      if (await partialFile.exists()) {
        startByte = await partialFile.length();
        final expectedBytes = ModelConfig.expectedSizeBytesForTier(tier);
        if (startByte > expectedBytes) {
          // Bigger than the real file, so it is damaged: start again from zero.
          await partialFile.delete();
          startByte = 0;
        } else if (startByte == expectedBytes) {
          // Fully downloaded earlier: verify it before using it.
          await _finishDownload(partialFile, modelFile, tier);
          return;
        }
      }

      final client = HttpClient();
      client.connectionTimeout = const Duration(seconds: 30);
      final request = await client.getUrl(
        Uri.parse(ModelConfig.downloadUrlForTier(tier)),
      );
      if (startByte > 0) {
        request.headers.set('Range', 'bytes=$startByte-');
      }
      final response = await request.close();

      if (response.statusCode == 200 || response.statusCode == 206) {
        // Only append to a partial file when the server actually honored the
        // Range request (206 + Content-Range). A 200 response sends the full
        // body, so appending would corrupt the file.
        final isResume = startByte > 0 &&
            response.statusCode == 206 &&
            response.headers.value('content-range') != null;

        int effectiveStartByte = 0;
        if (isResume) {
          effectiveStartByte = startByte;
        } else if (startByte > 0 && response.statusCode == 200) {
          // Server ignored the Range header; restart the download from zero.
          if (await partialFile.exists()) {
            await partialFile.delete();
          }
          effectiveStartByte = 0;
        }

        final headerLength = response.headers.value('content-length');
        final int totalBytes = headerLength != null
            ? effectiveStartByte + int.parse(headerLength)
            : ModelConfig.expectedSizeBytesForTier(tier);
        int receivedBytes = effectiveStartByte;

        final sink = partialFile.openWrite(
          mode: effectiveStartByte > 0 ? FileMode.append : FileMode.write,
        );

        try {
          await for (final chunk in response) {
            if (_downloadCanceled) {
              break;
            }
            sink.add(chunk);
            receivedBytes += chunk.length;
            final progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
            _updateStatus(ModelInfo(
              status: ModelStatus.downloading,
              displayName: ModelConfig.modelNameForTier(tier),
              progress: progress,
              tier: tier,
            ));
            onProgress?.call(progress, receivedBytes, totalBytes);
          }
        } finally {
          await sink.close();
          client.close();
        }

        if (_downloadCanceled) {
          // Always publish the cancelled state, otherwise listeners stay on
          // 'downloading' until the app restarts.
          _updateStatus(ModelInfo(
            status: ModelStatus.unavailable,
            displayName: ModelConfig.modelNameForTier(tier),
            tier: tier,
          ));
          return;
        }

        if (receivedBytes == totalBytes) {
          await _finishDownload(partialFile, modelFile, tier);
        } else {
          throw Exception(
            'Download incomplete: $receivedBytes of $totalBytes bytes',
          );
        }
      } else {
        throw Exception('Server returned status ${response.statusCode}');
      }
    } catch (e) {
      _updateStatus(ModelInfo(
        status: ModelStatus.error,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 0.0,
        errorMessage: e.toString(),
        tier: tier,
      ));
      rethrow;
    }
  }

  /// Checks a fully downloaded file (exact size + SHA-256), then installs and
  /// loads it. A damaged file is deleted so the next try starts clean.
  Future<void> _finishDownload(
    File partialFile,
    File modelFile,
    ModelTier tier,
  ) async {
    // Progress stays at 100% while the checksum is calculated (this can take
    // around 30 seconds on a slow phone).
    _updateStatus(ModelInfo(
      status: ModelStatus.downloading,
      displayName: 'Verifying download...',
      progress: 1.0,
      tier: tier,
    ));

    final fileSize = await partialFile.length();
    if (fileSize != ModelConfig.expectedSizeBytesForTier(tier)) {
      await partialFile.delete();
      throw Exception(
        'Downloaded file has the wrong size ($fileSize bytes). Please download again.',
      );
    }
    if (!await _matchesChecksum(partialFile, tier)) {
      await partialFile.delete();
      throw Exception(
        'Downloaded file is damaged (checksum mismatch). Please download again.',
      );
    }

    await partialFile.rename(modelFile.path);
    await _loadModel(tier: tier);
  }

  Future<bool> _matchesChecksum(File file, ModelTier tier) async {
    final expected = ModelConfig.sha256ForTier(tier).toLowerCase();
    if (expected.isEmpty) return true;
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString() == expected;
  }

  Future<void> cancelDownload() async {
    _downloadCanceled = true;
    try {
      final partial = File(_partialModelPath);
      if (await partial.exists()) {
        await partial.delete();
      }
    } catch (_) {
      // Best-effort cleanup; non-critical.
    }
  }

  Future<void> _loadModel({ModelTier tier = ModelTier.standard, int? contextSize}) async {
    try {
      final modelPath = await ModelConfig.modelPathForTier(tier);
      debugPrint('[ModelManager] Attempting to load model from: $modelPath');
      final file = File(modelPath);
      debugPrint('[ModelManager] File exists: ${await file.exists()}');
      if (await file.exists()) {
        debugPrint('[ModelManager] File size: ${await file.length()} bytes');
      }

      final deviceInfo = await DeviceInfo.detect();
      debugPrint('[ModelManager] Device RAM: ${deviceInfo.ramMB}MB, Free storage: ${deviceInfo.freeStorageMB}MB');

      final real = RealLLMService(
        modelPath: modelPath,
        contextSize: contextSize ?? ModelConfig.contextSizeForTier(tier),
        tier: tier,
      );
      await real.initialize();
      _service.dispose();
      _service = real;
      _loadedTier = tier;

      debugPrint('[ModelManager] Model loaded successfully');
      _updateStatus(ModelInfo(
        status: ModelStatus.ready,
        displayName: ModelConfig.modelNameForTier(tier),
        progress: 1.0,
        tier: tier,
      ));
    } catch (e) {
      _service.dispose();
      _service = MockLLMService();

      if (contextSize == null && ModelConfig.contextSizeForTier(tier) > 512) {
        debugPrint('[ModelManager] Failed with contextSize=${ModelConfig.contextSizeForTier(tier)}, retrying with 512...');
        try {
          await _loadModel(tier: tier, contextSize: 512);
          return;
        } catch (_) {
        }
      }

      debugPrint('[ModelManager] Failed to load model: $e');
      debugPrint('[ModelManager] Stack trace: ${StackTrace.current}');
      _updateStatus(ModelInfo(
        status: ModelStatus.error,
        displayName: ModelConfig.modelNameForTier(tier),
        errorMessage: e.toString(),
        tier: tier,
      ));
      rethrow;
    }
  }

  Future<String> generateResponse(String input) async {
    return _service.generateResponse(input);
  }

  Stream<String> generateStream(String prompt) {
    return _service.generateStream(prompt);
  }

  void cancelGeneration() {
    _service.cancel();
  }

  Future<bool> reloadModel({ModelTier tier = ModelTier.standard}) async {
    _service.dispose();
    _service = MockLLMService();
    if (await _verifyModel(tier)) {
      try {
        await _loadModel(tier: tier);
        return true;
      } catch (e) {
        debugPrint('[ModelManager] Model reload failed: $e');
      }
    } else {
      _updateStatus(ModelInfo(
        status: ModelStatus.unavailable,
        tier: tier,
      ));
    }
    return _info.isReady;
  }

  Future<void> deleteModel(ModelTier tier) async {
    _service.dispose();
    _service = MockLLMService();

    try {
      final modelPath = await ModelConfig.modelPathForTier(tier);
      final file = File(modelPath);
      if (await file.exists()) {
        await file.delete();
      }
      final partialPath = modelPath + '.part';
      final partial = File(partialPath);
      if (await partial.exists()) {
        await partial.delete();
      }
    } catch (e) {
      debugPrint('[ModelManager] Error deleting model: $e');
    }

    if (_loadedTier == tier) {
      _loadedTier = null;
      _updateStatus(ModelInfo(
        status: ModelStatus.unavailable,
        tier: tier,
      ));
    }
  }

  Future<void> cleanup() async {
    try {
      final dir = Directory(_modelDirPath);
      if (await dir.exists()) {
        await for (final entity in dir.list()) {
          if (entity is File) {
            final name = entity.uri.pathSegments.last;
            if (name.endsWith('.part')) {
              await entity.delete();
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[ModelManager] Cleanup error: $e');
    }
  }

  void _updateStatus(ModelInfo info) {
    _info = info;
    if (!_statusController.isClosed) {
      _statusController.add(info);
    }
  }
}