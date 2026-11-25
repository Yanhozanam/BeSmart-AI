import '../config/model_config.dart';
import 'model_manager.dart';

/// The model-download surface the download screen needs.
///
/// [ModelManager] is the production implementation. Tests implement this
/// interface directly so the controller can be exercised without a network or
/// a real file system.
abstract interface class DownloadApi {
  Stream<ModelInfo> get statusStream;
  ModelInfo get info;
  bool get isReady;
  ModelTier? get activeTier;
  ModelTier? get pendingDownloadTier;

  Future<void> downloadModel({
    void Function(double progress, int received, int total)? onProgress,
    ModelTier tier = ModelTier.standard,
  });

  Future<bool> verifyExistingModel({
    ModelTier tier = ModelTier.standard,
    void Function(int bytesHashed, int totalBytes)? onProgress,
  });

  Future<bool> canVerifyModel(ModelTier tier);
  Future<void> cancelDownload();
  void cancelVerification();
}
