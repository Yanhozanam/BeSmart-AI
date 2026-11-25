import 'dart:async';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/download_api.dart';
import 'package:be_smart_ai/services/model_manager.dart';

/// In-memory [DownloadApi] with explicit progress and status control.
class FakeDownloadApi implements DownloadApi {
  final StreamController<ModelInfo> _status =
      StreamController<ModelInfo>.broadcast();

  @override
  ModelInfo info = const ModelInfo();

  @override
  bool isReady = false;

  @override
  ModelTier? activeTier;

  @override
  ModelTier? pendingDownloadTier;

  int downloadCalls = 0;
  int verifyCalls = 0;
  int cancelDownloadCalls = 0;
  int cancelVerificationCalls = 0;
  ModelTier? lastDownloadTier;
  ModelTier? lastVerifyTier;

  bool canVerify = false;
  bool verifyResult = false;
  Object? downloadError;
  Object? verifyError;

  Completer<void>? downloadGate;
  Completer<void>? verifyGate;

  void Function(double progress, int received, int total)? onProgress;
  void Function(int bytesHashed, int total)? onVerifyProgress;

  @override
  Stream<ModelInfo> get statusStream => _status.stream;

  @override
  Future<void> downloadModel({
    void Function(double progress, int received, int total)? onProgress,
    ModelTier tier = ModelTier.standard,
  }) async {
    downloadCalls++;
    lastDownloadTier = tier;
    this.onProgress = onProgress;
    final gate = downloadGate;
    if (gate != null) await gate.future;
    final error = downloadError;
    if (error != null) throw error;
  }

  @override
  Future<bool> verifyExistingModel({
    ModelTier tier = ModelTier.standard,
    void Function(int bytesHashed, int totalBytes)? onProgress,
  }) async {
    verifyCalls++;
    lastVerifyTier = tier;
    onVerifyProgress = onProgress;
    final gate = verifyGate;
    if (gate != null) await gate.future;
    final error = verifyError;
    if (error != null) throw error;
    return verifyResult;
  }

  @override
  Future<bool> canVerifyModel(ModelTier tier) async => canVerify;

  @override
  Future<void> cancelDownload() async {
    cancelDownloadCalls++;
  }

  @override
  void cancelVerification() {
    cancelVerificationCalls++;
  }

  void emit(ModelInfo next) {
    info = next;
    _status.add(next);
  }

  void dispose() {
    _status.close();
  }
}
