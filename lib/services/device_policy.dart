import '../config/model_config.dart';

/// The single RAM/free-storage gate used by onboarding and settings.
///
/// Thresholds live in [ModelConfig] so the catalog and the UI cannot drift.
class DevicePolicy {
  const DevicePolicy._();

  static bool meetsStandardRequirements({
    required int ramMB,
    required int freeStorageMB,
  }) {
    return ramMB >= ModelConfig.minRamMB &&
        freeStorageMB >= ModelConfig.minFreeStorageMB;
  }

  static ModelTier recommendedTier({
    required int ramMB,
    required int freeStorageMB,
  }) {
    return meetsStandardRequirements(
      ramMB: ramMB,
      freeStorageMB: freeStorageMB,
    )
        ? ModelTier.standard
        : ModelTier.lite;
  }
}
