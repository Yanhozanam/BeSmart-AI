import 'dart:async';
import 'package:flutter/foundation.dart';
import '../config/model_config.dart';
import '../utils/debug_logger.dart';
import 'model_manager.dart';

// The app has one model-state type. The manager owns it; re-exporting it here
// keeps the existing `import 'model_service.dart'` call sites working.
export 'model_manager.dart' show ModelInfo, ModelStatus;

/// Result of a tier switch. A switch is refused while a generation is
/// running; the caller can distinguish that from a failed load.
enum ModelSwitchOutcome { switched, alreadyActive, refusedGenerating, failed }

class ModelService extends ChangeNotifier {
  final ModelManager _manager;

  /// True while a model is being loaded into memory.
  ValueListenable<bool> get loading => _manager.loading;
  ModelInfo _currentModel = const ModelInfo();
  final _progressController = StreamController<double>.broadcast();
  StreamSubscription<ModelInfo>? _subscription;

  Stream<double> get progressStream => _progressController.stream;
  ModelInfo get currentModel => _currentModel;
  ModelTier get currentTier => _currentModel.tier;

  /// [manager] is injectable so tests can drive the service with fake model
  /// services. Production always uses the [ModelManager] singleton.
  ModelService({ModelManager? manager})
      : _manager = manager ?? ModelManager() {
    _subscription = _manager.statusStream.listen(_onManagerStatus);
  }

  void _onManagerStatus(ModelInfo info) {
    _currentModel = info;
    if (!_progressController.isClosed) {
      _progressController.add(info.progress);
    }
    notifyListeners();
  }

  /// The manager's reason for not being ready, kept as reported so callers can
  /// tell a missing file, a model that is not loaded yet, and a failed load
  /// apart. The manager only reports [ModelStatus.ready] when it can answer.
  ModelStatus get _notReadyStatus {
    final status = _manager.info.status;
    return status == ModelStatus.ready ? ModelStatus.notLoaded : status;
  }

  Future<ModelSwitchOutcome> setTier(ModelTier tier) async {
    // Never dispose a model while its answer is streaming: the generation
    // owns the live service until it ends.
    if (_manager.isGenerating) {
      return ModelSwitchOutcome.refusedGenerating;
    }
    if (tier == _currentModel.tier && _currentModel.status == ModelStatus.ready) {
      return ModelSwitchOutcome.alreadyActive;
    }
    await _manager.initialize(tier: tier);
    // A failed switch keeps the previous model live, so report what the
    // manager actually holds rather than the requested tier.
    final info = _manager.info;
    _currentModel = info.copyWith(
      status: _manager.isReady ? ModelStatus.ready : _notReadyStatus,
    );
    notifyListeners();
    return _manager.isReady && info.tier == tier
        ? ModelSwitchOutcome.switched
        : ModelSwitchOutcome.failed;
  }

  /// Switches to [tier] and only then removes the previous tier's file. The
  /// previous model stays on disk while the switch is running, so a refused or
  /// failed switch loses nothing.
  Future<ModelSwitchOutcome> upgradeTier(ModelTier tier) async {
    final previousTier = _currentModel.tier;
    final outcome = await setTier(tier);
    if (outcome != ModelSwitchOutcome.switched || previousTier == tier) {
      return outcome;
    }
    try {
      await _manager.deleteModel(previousTier);
    } catch (e) {
      // The new model is live; failing to reclaim the old file must not turn a
      // successful upgrade into an error at the caller.
      logDebug('[ModelService] Could not delete $previousTier model: $e');
    }
    return outcome;
  }

  /// Points the next download at [tier] without touching the live model. Used
  /// when the target tier is not installed yet: the old model keeps answering
  /// until the download completes.
  void selectTierForDownload(ModelTier tier) {
    _manager.selectTier(tier);
    if (_manager.isReady) {
      // The live model keeps answering. Only the next download target changes;
      // reporting `missing` here would contradict ChatProvider, which still
      // generates from the old service, and the chat banner.
      notifyListeners();
      return;
    }
    _currentModel = _currentModel.copyWith(
      tier: tier,
      status: ModelStatus.missing,
    );
    notifyListeners();
  }

  Future<void> downloadCurrentTier() async {
    _currentModel = _currentModel.copyWith(status: ModelStatus.downloading, progress: 0.0);
    notifyListeners();
    try {
      await _manager.downloadModel(
        onProgress: (progress, received, total) {
          if (!_progressController.isClosed) {
            _progressController.add(progress);
          }
        },
        tier: _currentModel.tier,
      );
    } catch (e) {
      _currentModel = _currentModel.copyWith(
        status: ModelStatus.error,
        errorMessage: e.toString(),
      );
      notifyListeners();
      rethrow;
    }
  }

  /// Returns false when the active tier is refused by the manager; the live
  /// model stays ready and no status change is reported.
  Future<bool> deleteModel() async {
    try {
      await _manager.deleteModel(_currentModel.tier);
    } on ActiveModelDeletionRefused {
      return false;
    } on ModelBusyException {
      // A generation owns the live model; deleting now would pull the file out
      // from under an answer that is still streaming.
      return false;
    }
    _currentModel = _currentModel.copyWith(status: ModelStatus.missing);
    notifyListeners();
    return true;
  }

  Future<void> loadState() async {
    if (_manager.isReady) {
      _currentModel = _currentModel.copyWith(status: ModelStatus.ready);
    } else {
      _currentModel = _currentModel.copyWith(status: _notReadyStatus);
    }
    notifyListeners();
  }

  Future<bool> checkModelExists() async {
    return _manager.isReady;
  }

  Future<bool> tryInitializeModel() async {
    final success = await _manager.reloadModel(tier: _currentModel.tier);
    return success;
  }

  bool isModelReady(ModelTier tier) {
    return _currentModel.status == ModelStatus.ready && _currentModel.tier == tier;
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _progressController.close();
    super.dispose();
  }
}
