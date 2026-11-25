import 'package:flutter/foundation.dart';

import '../config/model_config.dart';
import 'device_info.dart';
import 'device_policy.dart';
import 'model_manager.dart';
import 'storage_service.dart';

/// Owns the onboarding decisions: the device check, the recommended and
/// selected tier, and the final persistence step.
///
/// The screen keeps only the carousel and rendering.
class OnboardingController extends ChangeNotifier {
  OnboardingController({
    StorageService? storage,
    ModelManager? modelManager,
    Future<DeviceInfo> Function()? detectDevice,
  })  : _storage = storage ?? StorageService(),
        _modelManager = modelManager ?? ModelManager(),
        _detectDevice = detectDevice ?? DeviceInfo.detect;

  final StorageService _storage;
  final ModelManager _modelManager;
  final Future<DeviceInfo> Function() _detectDevice;

  bool _checking = true;
  ModelTier _recommendedTier = ModelTier.standard;
  bool _canRunStandard = true;
  ModelTier _selectedTier = ModelTier.standard;

  bool get isChecking => _checking;
  ModelTier get recommendedTier => _recommendedTier;
  bool get canRunStandard => _canRunStandard;
  ModelTier get selectedTier => _selectedTier;

  /// Probes the device and picks the initial selection. The recommended tier
  /// is also the default selection, exactly as the screen did before.
  Future<void> check() async {
    final info = await _detectDevice();
    final canRunStandard = DevicePolicy.meetsStandardRequirements(
      ramMB: info.ramMB,
      freeStorageMB: info.freeStorageMB,
    );
    final recommended = DevicePolicy.recommendedTier(
      ramMB: info.ramMB,
      freeStorageMB: info.freeStorageMB,
    );

    _recommendedTier = recommended;
    _selectedTier = recommended;
    _canRunStandard = canRunStandard;
    _checking = false;
    notifyListeners();
  }

  void selectTier(ModelTier tier) {
    if (_selectedTier == tier) return;
    _selectedTier = tier;
    notifyListeners();
  }

  /// Persists the onboarding choice and reports whether the app can go straight
  /// to chat: the selected tier is the one already loaded and ready.
  Future<bool> finish() async {
    await _storage.setOnboardingDone();
    await _storage.setModelTier(_selectedTier);
    return _modelManager.isReady && _modelManager.info.tier == _selectedTier;
  }
}
