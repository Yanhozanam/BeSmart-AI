import 'dart:async';
import 'package:flutter/foundation.dart';
import 'model_manager.dart' as mgr;
import '../config/model_config.dart';

enum ModelStatus { notDownloaded, downloading, ready, error }

/// Result of a tier switch. A switch is refused while a generation is
/// running; the caller can distinguish that from a failed load.
enum ModelSwitchOutcome { switched, alreadyActive, refusedGenerating, failed }

class ModelInfo {
  final ModelTier tier;
  final ModelStatus status;
  final double progress;
  final String? error;

  const ModelInfo({
    this.tier = ModelTier.standard,
    this.status = ModelStatus.notDownloaded,
    this.progress = 0.0,
    this.error,
  });

  ModelInfo copyWith({
    ModelTier? tier,
    ModelStatus? status,
    double? progress,
    String? error,
  }) {
    return ModelInfo(
      tier: tier ?? this.tier,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      error: error ?? this.error,
    );
  }

  /// Download size of the tier in decimal megabytes, from the catalog.
  int get sizeMB => ModelConfig.expectedSizeBytesForTier(tier) ~/ (1000 * 1000);

  String get label =>
      '${tier == ModelTier.lite ? 'Lite' : 'Standard'} '
      '(${ModelConfig.displaySizeForTier(tier)})';
}

class ModelService extends ChangeNotifier {
  final mgr.ModelManager _manager;
  ModelInfo _currentModel = const ModelInfo();
  final _progressController = StreamController<double>.broadcast();
  StreamSubscription<mgr.ModelInfo>? _subscription;

  Stream<double> get progressStream => _progressController.stream;
  ModelInfo get currentModel => _currentModel;
  ModelTier get currentTier => _currentModel.tier;

  /// [manager] is injectable so tests can drive the service with fake model
  /// services. Production always uses the [ModelManager] singleton.
  ModelService({mgr.ModelManager? manager})
      : _manager = manager ?? mgr.ModelManager() {
    _subscription = _manager.statusStream.listen(_onManagerStatus);
  }

  void _onManagerStatus(mgr.ModelInfo info) {
    ModelStatus status;
    switch (info.status) {
      case mgr.ModelStatus.ready:
        status = ModelStatus.ready;
        break;
      case mgr.ModelStatus.error:
        status = ModelStatus.error;
        break;
      case mgr.ModelStatus.downloading:
        status = ModelStatus.downloading;
        break;
      case mgr.ModelStatus.unavailable:
        status = ModelStatus.notDownloaded;
        break;
    }

    _currentModel = _currentModel.copyWith(
      tier: info.tier,
      status: status,
      progress: info.progress,
      error: info.errorMessage,
    );

    if (!_progressController.isClosed) {
      _progressController.add(info.progress);
    }
    notifyListeners();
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
    _currentModel = _currentModel.copyWith(
      tier: info.tier,
      status: _manager.isReady ? ModelStatus.ready : ModelStatus.notDownloaded,
      error: info.errorMessage,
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
      debugPrint('[ModelService] Could not delete $previousTier model: $e');
    }
    return outcome;
  }

  /// Points the next download at [tier] without touching the live model. Used
  /// when the target tier is not installed yet: the old model keeps answering
  /// until the download completes.
  void selectTierForDownload(ModelTier tier) {
    _manager.selectTier(tier);
    _currentModel = _currentModel.copyWith(
      tier: tier,
      status: ModelStatus.notDownloaded,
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
      _currentModel = _currentModel.copyWith(status: ModelStatus.error, error: e.toString());
      notifyListeners();
      rethrow;
    }
  }

  /// Returns false when the active tier is refused by the manager; the live
  /// model stays ready and no status change is reported.
  Future<bool> deleteModel() async {
    try {
      await _manager.deleteModel(_currentModel.tier);
    } on mgr.ActiveModelDeletionRefused {
      return false;
    }
    _currentModel = _currentModel.copyWith(status: ModelStatus.notDownloaded);
    notifyListeners();
    return true;
  }

  Future<void> loadState() async {
    if (_manager.isReady) {
      _currentModel = _currentModel.copyWith(status: ModelStatus.ready);
    } else {
      _currentModel = _currentModel.copyWith(status: ModelStatus.notDownloaded);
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