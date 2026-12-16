import 'package:path_provider/path_provider.dart';

enum ModelTier { lite, standard }

class ModelConfig {
  // LITE TIER - BeSmart Lite (Qwen2.5 1.5B, Q3_K_M)
  static const String liteModelName = 'BeSmart Lite';
  static const String liteDownloadUrl =
      'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q3_k_m.gguf';
  static const String liteFileName = 'qwen2.5-1.5b-instruct-q3_k_m.gguf';
  // Exact size and SHA-256 published by Hugging Face for this file.
  static const int liteExpectedSizeBytes = 924455968;
  static const String liteSha256 =
      '58cb5c05ecef48e82961f1a2be6544145ea26136f69dddda4bbbd092f0e4b993';
  // Context = how many tokens the model can "remember" (prompt + answer).
  // The old value (256) was too small for real questions. The memory cost of
  // a bigger context is small for this model; verify on a real 4 GB phone.
  static const int liteContextSize = 1024;
  static const int liteMaxTokens = 320;

  // STANDARD TIER - BeSmart Standard (Gemma 2 2B, Q4_K_M)
  static const String stdModelName = 'BeSmart Standard';
  static const String stdDownloadUrl =
      'https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q4_K_M.gguf';
  static const String stdFileName = 'gemma-2-2b-it-Q4_K_M.gguf';
  // Exact size and SHA-256 published by Hugging Face for this file.
  static const int stdExpectedSizeBytes = 1708582752;
  static const String stdSha256 =
      'e0aee85060f168f0f2d8473d7ea41ce2f3230c1bc1374847505ea599288a7787';
  static const int stdContextSize = 4096;
  static const int stdMaxTokens = 512;

  // SHARED
  static const int threads = 4;
  static const double temperature = 0.7;
  static const double topP = 0.95;
  static const String systemPrompt =
      'You are BeSmart, a friendly offline AI assistant for students and for '
      'anyone with questions. Always reply in the same language as the user '
      '(French or English). Give clear, correct and complete answers in simple '
      'words. If you are not sure about something, say so instead of guessing.';

  static String modelNameForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteModelName : stdModelName;
  static String downloadUrlForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteDownloadUrl : stdDownloadUrl;
  static String fileNameForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteFileName : stdFileName;
  static int expectedSizeBytesForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteExpectedSizeBytes : stdExpectedSizeBytes;
  static String sha256ForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteSha256 : stdSha256;
  static int contextSizeForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteContextSize : stdContextSize;
  static int maxTokensForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteMaxTokens : stdMaxTokens;

  /// Download size in megabytes (decimal, like Hugging Face shows it).
  static int sizeMBForTier(ModelTier tier) =>
      (expectedSizeBytesForTier(tier) / 1000000).round();

  /// Human-readable size for screens, always matching the real file,
  /// e.g. "924 MB" or "1.71 GB".
  static String sizeLabelForTier(ModelTier tier) {
    final bytes = expectedSizeBytesForTier(tier);
    if (bytes >= 1000000000) {
      return '${(bytes / 1000000000).toStringAsFixed(2)} GB';
    }
    return '${(bytes / 1000000).round()} MB';
  }

  static Future<String> get modelDirectory async {
    final docsDir = await getApplicationDocumentsDirectory();
    return docsDir.path;
  }

  static Future<String> modelPathForTier(ModelTier tier) async {
    final dir = await modelDirectory;
    return '$dir/${fileNameForTier(tier)}';
  }

  static Future<String> partialModelPathForTier(ModelTier tier) async {
    final dir = await modelDirectory;
    return '$dir/${fileNameForTier(tier)}.part';
  }
}
