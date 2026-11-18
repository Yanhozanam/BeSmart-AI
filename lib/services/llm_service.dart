import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:llamafu/llamafu.dart';
import 'package:path_provider/path_provider.dart';
import '../config/model_config.dart';

abstract class LLMService {
  Future<String> generateResponse(String input);
  Stream<String> generateStream(String prompt);
  void cancel();
  bool get isAvailable;
  Future<void> initialize();
  void dispose();
}

class MockLLMService implements LLMService {
  @override
  bool get isAvailable => true;

  @override
  Future<void> initialize() async {}

  @override
  void dispose() {}

  @override
  void cancel() {}

  @override
  Future<String> generateResponse(String input) async {
    await Future.delayed(const Duration(milliseconds: 800));
    return "That's a great question! As BeSmart, I'm here to help you with your studies. I can assist with explanations, summaries, and study tips. What subject are you working on?";
  }

  @override
  Stream<String> generateStream(String prompt) async* {
    final words = "That's a great question! As BeSmart, I'm here to help you with your studies. I can assist with explanations, summaries, and study tips. What subject are you working on?".split(' ');
    for (final word in words) {
      yield '$word ';
      await Future.delayed(const Duration(milliseconds: 60));
    }
  }
}

class RealLLMService implements LLMService {
  final String modelPath;
  final int contextSize;
  final ModelTier tier;
  Llamafu? _llamafu;

  RealLLMService({
    required this.modelPath,
    this.contextSize = 256,
    this.tier = ModelTier.standard,
  });

  @override
  bool get isAvailable => _llamafu != null;

  @override
  Future<void> initialize() async {
    _llamafu?.close();
    _llamafu = null;
    await _tryLoad(modelPath);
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

      _llamafu = await Llamafu.init(
        modelPath: path,
        threads: ModelConfig.threads,
        contextSize: contextSize,
      );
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

    final tempDir = await getTemporaryDirectory();
    final fallbackPath = '${tempDir.path}/model.gguf';
    final fallbackFile = File(fallbackPath);

    await fallbackFile.parent.create(recursive: true);
    await originalFile.copy(fallbackPath);
    debugPrint('[RealLLMService] Copied model to fallback path: $fallbackPath');
    debugPrint('[RealLLMService] Fallback file exists: ${await fallbackFile.exists()}');
    debugPrint('[RealLLMService] Fallback file size: ${await fallbackFile.length()} bytes');
    debugPrint('[RealLLMService] Fallback path length: ${fallbackPath.length}');
    debugPrint('[RealLLMService] Fallback path has "..": ${fallbackPath.contains('..')}');
    debugPrint('[RealLLMService] Fallback path contains /proc/: ${fallbackPath.contains('/proc/')}');
    debugPrint('[RealLLMService] Fallback path contains /dev/: ${fallbackPath.contains('/dev/')}');

    _llamafu = await Llamafu.init(
      modelPath: fallbackPath,
      threads: ModelConfig.threads,
      contextSize: contextSize,
    );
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