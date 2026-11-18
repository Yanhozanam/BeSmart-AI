import 'package:path_provider/path_provider.dart';
import '../utils/size_formatter.dart';

enum ModelTier { lite, standard }

class ModelConfig {
  // LITE TIER - BeSmart Lite (1.5B)
  static const String liteModelName = 'BeSmart Lite';
  static const String liteDownloadUrl =
      'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q3_k_m.gguf';
  static const String liteFileName = 'qwen2.5-1.5b-instruct-q3_k_m.gguf';
  // Verified from the download host (HTTP HEAD Content-Length).
  static const int liteExpectedSizeBytes = 924455968;
  static const int liteContextSize = 256;
  static const int liteMaxTokens = 150;

  // STANDARD TIER - BeSmart Standard (2B)
  static const String stdModelName = 'BeSmart Standard';
  static const String stdDownloadUrl =
      'https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/main/gemma-2-2b-it-Q4_K_M.gguf';
  static const String stdFileName = 'gemma-2-2b-it-Q4_K_M.gguf';
  // Verified from the download host (HTTP HEAD Content-Length).
  static const int stdExpectedSizeBytes = 1708582752;
  static const int stdContextSize = 4096;
  static const int stdMaxTokens = 512;

  // SHARED
  static const int threads = 4;
  static const double temperature = 0.7;
  static const double topP = 0.95;
  static const String systemPrompt = 'You are BeSmart. Be brief and direct.';

  static String modelNameForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteModelName : stdModelName;
  static String downloadUrlForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteDownloadUrl : stdDownloadUrl;
  static String fileNameForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteFileName : stdFileName;
  static int expectedSizeBytesForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteExpectedSizeBytes : stdExpectedSizeBytes;

  /// The size text shown for [tier], derived from its catalog byte count.
  static String displaySizeForTier(ModelTier tier) =>
      formatModelSize(expectedSizeBytesForTier(tier));
  static int contextSizeForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteContextSize : stdContextSize;
  static int maxTokensForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteMaxTokens : stdMaxTokens;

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