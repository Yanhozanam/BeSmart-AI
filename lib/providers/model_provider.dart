import 'package:flutter/foundation.dart';
import '../config/model_config.dart';
import '../services/device_info.dart';
import '../services/model_service.dart';
import '../services/model_switch_flow.dart';
import '../services/storage_service.dart';

class ModelProvider extends ChangeNotifier {
  ModelProvider({
    ModelService? service,
    StorageService? storage,
    Future<DeviceInfo> Function()? detectDevice,
  })  : _service = service ?? ModelService(),
        _storage = storage,
        _detectDevice = detectDevice {
    _service.addListener(_onServiceChange);
    _load();
  }

  final ModelService _service;
  final StorageService? _storage;
  final Future<DeviceInfo> Function()? _detectDevice;
  ModelSwitchFlow? _switchFlow;

  ModelInfo get currentModel => _service.currentModel;

  /// True while a model is being loaded into memory.
  ValueListenable<bool> get loading => _service.loading;
  ModelTier get currentTier => _service.currentTier;
  bool get isReady => _service.currentModel.status == ModelStatus.ready;

  /// The settings screen's switch/delete decisions, owned here instead of in
  /// the screen so the UI only renders results.
  ModelSwitchFlow get switchFlow => _switchFlow ??= ModelSwitchFlow(
        upgradeTier: upgradeTier,
        selectTierForDownload: selectTierForDownload,
        deleteModel: deleteModel,
        storage: _storage,
        detectDevice: _detectDevice,
      );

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
