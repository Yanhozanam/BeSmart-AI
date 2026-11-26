import '../config/model_config.dart';
import '../services/device_info.dart';
import '../services/device_policy.dart';
import '../services/model_manager.dart';
import '../services/storage_service.dart';
import 'model_service.dart';

/// Outcome of a tier switch, for the caller that asked for it.
class ModelSwitchResult {
  const ModelSwitchResult({
    required this.outcome,
    required this.refused,
    required this.failed,
  });

  /// The service verdict: switched, alreadyActive, refusedGenerating or failed.
  final ModelSwitchOutcome outcome;

  /// True when the switch was refused because a generation owns the model.
  /// The chat keeps answering; nothing was persisted or deleted.
  final bool refused;

  /// True when the switch failed and the previous model is still the live one.
  final bool failed;

  bool get committed => !refused;
}

/// What happened to a delete the user was asked to confirm.
class ModelDeleteResult {
  const ModelDeleteResult({required this.deleted, this.failures = const []});

  /// True when every file was removed. False when the delete was refused
  /// because the model is in use, or when it failed.
  final bool deleted;

  /// One entry per path that could not be removed, with the OS reason.
  final List<String> failures;

  bool get refused => !deleted && failures.isEmpty;

  bool get failed => failures.isNotEmpty;
}

/// Owns the settings screen's model switch and delete decisions.
///
/// The screen keeps only the dialogs and navigation; every rule about when a
/// switch is offered, persisted, retried or refused lives here.
class ModelSwitchFlow {
  ModelSwitchFlow({
    required Future<ModelSwitchOutcome> Function(ModelTier) upgradeTier,
    required void Function(ModelTier) selectTierForDownload,
    required Future<bool> Function() deleteModel,
    StorageService? storage,
    Future<DeviceInfo> Function()? detectDevice,
  })  : _upgradeTier = upgradeTier,
        _selectTierForDownload = selectTierForDownload,
        _deleteModel = deleteModel,
        _storage = storage,
        _detectDevice = detectDevice;

  final Future<ModelSwitchOutcome> Function(ModelTier) _upgradeTier;
  final void Function(ModelTier) _selectTierForDownload;
  final Future<bool> Function() _deleteModel;
  final StorageService? _storage;
  final Future<DeviceInfo> Function()? _detectDevice;

  /// True when asking for the standard tier on this device needs the user
  /// confirmation because the RAM/free-storage gate is not met.
  Future<bool> needsResourceWarning(
    ModelTier tier, {
    Future<DeviceInfo> Function()? detectDevice,
  }) async {
    if (tier != ModelTier.standard) return false;
    final info = await (detectDevice ?? _detectDevice ?? DeviceInfo.detect)();
    return !DevicePolicy.meetsStandardRequirements(
      ramMB: info.ramMB,
      freeStorageMB: info.freeStorageMB,
    );
  }

  /// Runs the upgrade and reports the verdict.
  ///
  /// On a refused switch nothing is persisted and no download is targeted.
  /// On a failed switch the previous model is still live and the next download
  /// is pointed at the requested tier.
  Future<ModelSwitchResult> switchTier(ModelTier tier) async {
    final outcome = await _upgradeTier(tier);
    final refused = outcome == ModelSwitchOutcome.refusedGenerating;
    if (refused) {
      return ModelSwitchResult(outcome: outcome, refused: true, failed: false);
    }
    final storage = _storage;
    if (storage != null) {
      await storage.setModelTier(tier);
    }
    if (outcome == ModelSwitchOutcome.failed) {
      _selectTierForDownload(tier);
    }
    return ModelSwitchResult(outcome: outcome, refused: false, failed: outcome == ModelSwitchOutcome.failed);
  }

  /// Deletes the current model, reporting refusal and failure as data instead
  /// of throwing, so the screen can render the right dialog.
  Future<ModelDeleteResult> deleteModel() async {
    try {
      final deleted = await _deleteModel();
      return ModelDeleteResult(deleted: deleted);
    } on ModelDeletionFailed catch (e) {
      return ModelDeleteResult(deleted: false, failures: e.failures);
    }
  }
}
