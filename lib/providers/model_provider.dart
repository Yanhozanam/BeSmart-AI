import 'package:flutter/foundation.dart';
import '../config/model_config.dart';
import '../services/model_service.dart';

class ModelProvider extends ChangeNotifier {
  final ModelService _service;

  ModelInfo get currentModel => _service.currentModel;
  ModelTier get currentTier => _service.currentTier;
  bool get isReady => _service.currentModel.status == ModelStatus.ready;

  /// [service] is injectable so tests can supply a manager with fake services.
  ModelProvider({ModelService? service}) : _service = service ?? ModelService() {
    _service.addListener(_onServiceChange);
    _load();
  }

  void _onServiceChange() {
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      await _service.loadState();
    } catch (_) {
      notifyListeners();
    }
  }

  Future<void> download() async {
    await _service.downloadCurrentTier();
    notifyListeners();
  }

  Future<bool> deleteModel() async {
    final deleted = await _service.deleteModel();
    notifyListeners();
    return deleted;
  }

  Future<ModelSwitchOutcome> switchTier(ModelTier tier) async {
    final outcome = await _service.setTier(tier);
    notifyListeners();
    return outcome;
  }

  /// Switches to [tier] and removes the previous model file only once the new
  /// tier is live. See [ModelService.upgradeTier].
  Future<ModelSwitchOutcome> upgradeTier(ModelTier tier) async {
    final outcome = await _service.upgradeTier(tier);
    notifyListeners();
    return outcome;
  }

  /// Targets the following download at [tier] while the live model keeps
  /// serving. Used when the requested tier is not installed yet.
  void selectTierForDownload(ModelTier tier) {
    _service.selectTierForDownload(tier);
    notifyListeners();
  }

  bool isModelReady(ModelTier tier) => _service.isModelReady(tier);

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    _service.dispose();
    super.dispose();
  }
}