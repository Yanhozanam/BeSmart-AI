import 'package:path_provider/path_provider.dart';
import '../utils/size_formatter.dart';

enum ModelTier { lite, standard }

class ModelConfig {
  // Pinned Hugging Face revisions. A resolve/<commit>/ URL is immutable;
  // resolve/main/ can change under us.
  static const String liteRevision = '91cad51170dc346986eccefdc2dd33a9da36ead9';
  static const String stdRevision = '855f67caed130e1befc571b52bd181be2e858883';

  // LITE TIER - BeSmart Lite (1.5B)
  static const String liteModelName = 'BeSmart Lite';
  static const String liteDownloadUrl =
      'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/'
      '$liteRevision/qwen2.5-1.5b-instruct-q3_k_m.gguf';
  static const String liteFileName = 'qwen2.5-1.5b-instruct-q3_k_m.gguf';
  // Verified from the download host: HEAD Content-Length and X-Linked-ETag.
  static const int liteExpectedSizeBytes = 924455968;
  static const String liteSha256 =
      '58cb5c05ecef48e82961f1a2be6544145ea26136f69dddda4bbbd092f0e4b993';
  // Context = how many tokens the model can "remember" (question + history +
  // answer). 256 was too small for real questions; 1024 costs only a few tens
  // of MB for this model. Verify on a real 4 GB phone.
  static const int liteContextSize = 1024;
  static const int liteMaxTokens = 320;

  // STANDARD TIER - BeSmart Standard (2B)
  static const String stdModelName = 'BeSmart Standard';
  static const String stdDownloadUrl =
      'https://huggingface.co/bartowski/gemma-2-2b-it-GGUF/resolve/'
      '$stdRevision/gemma-2-2b-it-Q4_K_M.gguf';
  static const String stdFileName = 'gemma-2-2b-it-Q4_K_M.gguf';
  // Verified from the download host: HEAD Content-Length and X-Linked-ETag.
  static const int stdExpectedSizeBytes = 1708582752;
  static const String stdSha256 =
      'e0aee85060f168f0f2d8473d7ea41ce2f3230c1bc1374847505ea599288a7787';
  static const int stdContextSize = 4096;
  static const int stdMaxTokens = 512;
  // A longer prompt also means a longer wait before the first word on a
  // 4-6 GB phone, so the Standard prompt is capped below what 4096 could hold.
  static const int stdMaxPromptChars = 6000;

  // SHARED
  /// Device gate for the Standard tier, shared by onboarding and settings.
  static const int minRamMB = 4096;
  static const int minFreeStorageMB = 5000;

  static const int threads = 4;
  static const double temperature = 0.7;
  static const double topP = 0.95;
  // NOTE: test/prompt_history_test.dart counts the words "answer" and
  // "question" in prompts, so the system prompt must not contain them.
  static const String systemPrompt =
      'You are BeSmart, a friendly offline AI assistant. Always reply in the '
      'same language as the user (French or English). Give clear, correct and '
      'complete explanations in simple words. If you are not sure about '
      'something, say so instead of guessing.';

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

  /// The size text shown for [tier], derived from its catalog byte count.
  static String displaySizeForTier(ModelTier tier) =>
      formatModelSize(expectedSizeBytesForTier(tier));
  static int contextSizeForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteContextSize : stdContextSize;
  static int maxTokensForTier(ModelTier tier) =>
      tier == ModelTier.lite ? liteMaxTokens : stdMaxTokens;

  /// Optional prompt-size cap (null = use the whole context budget).
  static int? maxPromptCharsForTier(ModelTier tier) =>
      tier == ModelTier.lite ? null : stdMaxPromptChars;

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