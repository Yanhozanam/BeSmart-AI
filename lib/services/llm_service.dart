import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:llamafu/llamafu.dart';
import 'package:path_provider/path_provider.dart';
import '../config/model_config.dart';
import 'device_info.dart';

abstract class LLMService {
  Future<String> generateResponse(String input);
  Stream<String> generateStream(String prompt);
  void cancel();
  bool get isAvailable;
  Future<void> initialize();
  void dispose();
}

/// Free bytes on the volume holding [path], or null when that cannot be read.
///
/// Callers that must not copy blindly treat null as "unknown, refuse".
typedef FreeSpaceProbe = Future<int?> Function(String path);

/// Loads a backend from a model path. Injectable so the fallback copy can be
/// exercised on a host without native code.
typedef BackendLoader = Future<void> Function(String path);

class RealLLMService implements LLMService {
  final String modelPath;
  final int contextSize;
  final ModelTier tier;
  Llamafu? _llamafu;

  /// Margin the fallback copy must leave free on top of the file's own size.
  static const int fallbackSpaceMarginBytes = 500 * 1024 * 1024;

  /// Original model paths for which a cache copy was already attempted.
  static final Set<String> _cacheCopyAttempted = <String>{};

  final FreeSpaceProbe _freeSpaceProbe;
  final BackendLoader? _backendLoader;

  @visibleForTesting
  static void resetCacheCopyAttemptsForTesting() {
    _cacheCopyAttempted.clear();
  }

  RealLLMService({
    required this.modelPath,
    this.contextSize = 256,
    this.tier = ModelTier.standard,
    @visibleForTesting FreeSpaceProbe? freeSpaceProbe,
    @visibleForTesting BackendLoader? backendLoader,
  })  : _freeSpaceProbe = freeSpaceProbe ?? DeviceInfo.freeBytesAt,
        _backendLoader = backendLoader;

  @override
  bool get isAvailable => _llamafu != null;

  @override
  Future<void> initialize() async {
    _llamafu?.close();
    _llamafu = null;
    await _tryLoad(modelPath);
  }

  Future<void> _loadFrom(String path) async {
    final loader = _backendLoader;
    if (loader != null) {
      await loader(path);
      return;
    }
    _llamafu = await Llamafu.init(
      modelPath: path,
      threads: ModelConfig.threads,
      contextSize: contextSize,
    );
  }

  Future<void> _tryLoad(String path) async {
    final file = File(path);
    debugPrint('[RealLLMService] Loading model from: $path');
    final exists = await file.exists();
    debugPrint('[RealLLMService] File exists: $exists');
    if (exists) {
      final size = await file.length();
      debugPrint('[RealLLMService] File size: $size bytes');
      if (size < 1000000) {
        debugPrint('[RealLLMService] WARNING: File is suspiciously small ($size bytes)');
      }
    } else {
      debugPrint('[RealLLMService] ERROR: Model file does not exist at path');
    }

    try {
      debugPrint('[RealLLMService] Path length: ${path.length}');
      debugPrint('[RealLLMService] Path has null byte: ${path.contains('\0')}');
      debugPrint('[RealLLMService] Path has "..": ${path.contains('..')}');
      debugPrint('[RealLLMService] Path starts with /etc/: ${path.startsWith('/etc/')}');
      debugPrint('[RealLLMService] Path starts with /usr/: ${path.startsWith('/usr/')}');
      debugPrint('[RealLLMService] Path starts with /system/: ${path.startsWith('/system/')}');
      debugPrint('[RealLLMService] Path contains /proc/: ${path.contains('/proc/')}');
      debugPrint('[RealLLMService] Path contains /dev/: ${path.contains('/dev/')}');
      debugPrint('[RealLLMService] Path > 4096: ${path.length > 4096}');

      await _loadFrom(path);
    } catch (e) {
      debugPrint('[RealLLMService] Error loading from original path: $e');
      debugPrint('[RealLLMService] Error type: ${e.runtimeType}');

      debugPrint('[RealLLMService] Trying fallback path in temp directory...');
      try {
        await _tryLoadFromFallback(file);
        debugPrint('[RealLLMService] Model loaded successfully from fallback path');
        return;
      } catch (fallbackError) {
        debugPrint('[RealLLMService] Fallback also failed: $fallbackError');
        throw Exception(
          'Model load failed: $e (fallback error: $fallbackError)',
        );
      }
    }
  }

  Future<void> _tryLoadFromFallback(File originalFile) async {
    if (!await originalFile.exists()) {
      throw Exception('Original model file not found at ${originalFile.path}');
    }

    // Copying a multi-gigabyte model is the most expensive thing startup can
    // do. One attempt per installed file, ever: a retry would just copy again
    // into the same failing path.
    if (_cacheCopyAttempted.contains(originalFile.path)) {
      throw StateError(
        'Fallback copy already attempted for ${originalFile.path}',
      );
    }

    final size = await originalFile.length();
    final tempDir = await getTemporaryDirectory();
    final free = await _freeSpaceProbe(tempDir.path);
    if (free == null) {
      throw StateError(
        'Cannot read free space for ${tempDir.path}; refusing to copy',
      );
    }
    final required = size + fallbackSpaceMarginBytes;
    if (free < required) {
      throw StateError(
        'Not enough free space for the fallback copy: '
        'need $required bytes, have $free',
      );
    }

    _cacheCopyAttempted.add(originalFile.path);
    final fallbackPath = '${tempDir.path}/besmartai-fallback-${tier.name}.gguf';
    final fallbackFile = File(fallbackPath);

    await fallbackFile.parent.create(recursive: true);
    try {
      await originalFile.copy(fallbackPath);
      debugPrint('[RealLLMService] Copied model to fallback path: $fallbackPath');
      await _loadFrom(fallbackPath);
    } finally {
      // The backend keeps its own handle to the file. Removing the copy after
      // success frees the disk space; on Windows a still-open file simply
      // stays until the process closes.
      try {
        if (await fallbackFile.exists()) {
          await fallbackFile.delete();
        }
      } catch (e) {
        debugPrint('[RealLLMService] Could not delete fallback copy: $e');
      }
    }
  }

  @override
  Future<String> generateResponse(String prompt) async {
    if (_llamafu == null) throw Exception('Model not initialized');
    return await _llamafu!.complete(
      prompt: prompt,
      maxTokens: ModelConfig.maxTokensForTier(tier),
      temperature: ModelConfig.temperature,
    );
  }

  @override
  Stream<String> generateStream(String prompt) async* {
    if (_llamafu == null) throw Exception('Model not initialized');
    yield* _llamafu!.completeStream(
      prompt: prompt,
      maxTokens: ModelConfig.maxTokensForTier(tier),
      temperature: ModelConfig.temperature,
    );
  }

  @override
  void cancel() {
    _llamafu?.cancelStream();
  }

  @override
  void dispose() {
    final llamafu = _llamafu;
    _llamafu = null;
    llamafu?.close();
  }
}

String sanitizeModelResponse(String text) {
  const startTag = '<|channel>thought';
  const endTag = '<channel|>';
  
  String result = text;
  int startIndex = 0;
  while (true) {
    startIndex = result.indexOf(startTag, startIndex);
    if (startIndex == -1) break;
    final endIndex = result.indexOf(endTag, startIndex);
    if (endIndex == -1) {
      result = result.substring(0, startIndex);
      break;
    }
    result = result.substring(0, startIndex) + result.substring(endIndex + endTag.length);
    startIndex = 0;
  }
  return result.trim();
}

String sanitizeModelHistory(String text) {
  return sanitizeModelResponse(text);
}