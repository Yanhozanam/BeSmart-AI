import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/model_config.dart';
import 'download_api.dart';
import 'model_manager.dart';

/// Which failure the screen is showing. `none` means no failure.
enum DownloadErrorKind { none, download, load, trust }

/// The download screen's immutable view state.
@immutable
class DownloadViewState {
  const DownloadViewState({
    this.tier = ModelTier.standard,
    this.phase = DownloadPhase.preparing,
    this.progress = 0.0,
    this.received = 0,
    this.total = 0,
    this.errorKind = DownloadErrorKind.none,
    this.errorMessage = '',
    this.canVerify = false,
    this.speedBytesPerSec = 0,
    this.etaSeconds = 0,
  });

  final ModelTier tier;
  final DownloadPhase phase;
  final double progress;
  final int received;
  final int total;
  final DownloadErrorKind errorKind;
  final String errorMessage;
  final bool canVerify;
  final int speedBytesPerSec;
  final int etaSeconds;

  bool get isDownloading => phase == DownloadPhase.downloading;
  bool get isVerifying => phase == DownloadPhase.verifying;
  bool get isReady => phase == DownloadPhase.ready;
  bool get hasError => phase == DownloadPhase.failed;
  bool get isLoadError =>
      hasError && errorKind == DownloadErrorKind.load;
  bool get isTrustError =>
      hasError && errorKind == DownloadErrorKind.trust;

  DownloadViewState copyWith({
    ModelTier? tier,
    DownloadPhase? phase,
    double? progress,
    int? received,
    int? total,
    DownloadErrorKind? errorKind,
    String? errorMessage,
    bool? canVerify,
    int? speedBytesPerSec,
    int? etaSeconds,
  }) {
    return DownloadViewState(
      tier: tier ?? this.tier,
      phase: phase ?? this.phase,
      progress: progress ?? this.progress,
      received: received ?? this.received,
      total: total ?? this.total,
      errorKind: errorKind ?? this.errorKind,
      errorMessage: errorMessage ?? this.errorMessage,
      canVerify: canVerify ?? this.canVerify,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      etaSeconds: etaSeconds ?? this.etaSeconds,
    );
  }
}

enum DownloadPhase { preparing, downloading, verifying, failed, ready }

/// Owns the download screen's decisions: tier selection, partial-file resume,
/// progress/speed/ETA, failures, verification and the one-shot ready signal.
///
/// The screen only renders [state] and calls the action methods.
class DownloadController extends ChangeNotifier {
  DownloadController({
    DownloadApi? manager,
    Future<int?> Function(ModelTier tier)? partialSize,
    DateTime Function()? clock,
  })  : _manager = manager ?? ModelManager(),
        _partialSize = partialSize,
        _clock = clock ?? DateTime.now;

  final DownloadApi _manager;
  final Future<int?> Function(ModelTier tier)? _partialSize;
  final DateTime Function() _clock;

  DownloadViewState _state = const DownloadViewState();
  StreamSubscription<ModelInfo>? _subscription;
  bool _started = false;
  bool _ready = false;
  bool _disposed = false;
  DateTime? _lastSpeedCheck;
  int _lastSpeedBytes = 0;
  int _speedBytesPerSec = 0;

  DownloadViewState get state => _state;

  /// Subscribes to the manager and starts the download if needed.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    _subscription = _manager.statusStream.listen(_onStatus);

    final tier = _manager.pendingDownloadTier ?? _manager.info.tier;
    _state = _state.copyWith(
      tier: tier,
      total: ModelConfig.expectedSizeBytesForTier(tier),
    );

    // A model for another tier may still be live. Only the requested tier
    // being ready means there is nothing to download.
    if (_manager.isReady && _manager.activeTier == tier) {
      _markReady();
      return;
    }

    final info = _manager.info;
    if (info.status == ModelStatus.unverified) {
      _setFailed(DownloadErrorKind.trust, info.errorMessage ?? '');
      await _refreshCanVerify();
      return;
    }

    final partial = await _readPartialSize(tier);
    if (!_disposed && partial != null && partial > 0) {
      _state = _state.copyWith(
        received: partial,
        progress: (partial / _state.total).clamp(0.0, 1.0),
      );
      _notify();
    }

    await _startDownload();
  }

  /// Returns true once when the model became ready, then false until the next
  /// ready event. The screen uses this to navigate exactly once.
  bool consumeReady() {
    if (!_ready) return false;
    _ready = false;
    return true;
  }

  Future<void> retry() => _startDownload();

  Future<void> verify() async {
    final tier = _state.tier;
    _state = _state.copyWith(
      phase: DownloadPhase.verifying,
      canVerify: false,
      progress: 0.0,
      received: 0,
      total: ModelConfig.expectedSizeBytesForTier(tier),
      errorKind: DownloadErrorKind.none,
      errorMessage: '',
    );
    _notify();

    try {
      final verified = await _manager.verifyExistingModel(
        tier: tier,
        onProgress: (int bytesHashed, int total) {
          if (_disposed) return;
          _state = _state.copyWith(
            received: bytesHashed,
            total: total,
            progress: total == 0 ? 1.0 : bytesHashed / total,
          );
          _notify();
        },
      );
      if (_disposed) return;
      if (!verified && _manager.info.status == ModelStatus.unverified) {
        // Cancelled: the file is untouched, so offer verification again.
        _state = _state.copyWith(
          phase: DownloadPhase.failed,
          errorKind: DownloadErrorKind.trust,
          errorMessage: _manager.info.errorMessage ?? '',
          progress: 0.0,
          received: 0,
        );
        _notify();
      }
    } catch (e) {
      _setFailed(DownloadErrorKind.load, e.toString());
    } finally {
      if (!_disposed) {
        if (_state.isVerifying) {
          _state = _state.copyWith(phase: DownloadPhase.preparing);
          _notify();
        }
        unawaited(_refreshCanVerify());
      }
    }
  }

  Future<void> cancel() async {
    if (_state.isVerifying) {
      _manager.cancelVerification();
      _state = _state.copyWith(
        phase: DownloadPhase.failed,
        errorKind: DownloadErrorKind.trust,
        errorMessage: _manager.info.errorMessage ?? 'Verification cancelled.',
        progress: 0.0,
        received: 0,
        canVerify: false,
      );
      _notify();
      unawaited(_refreshCanVerify());
      return;
    }
    await _manager.cancelDownload();
    _state = _state.copyWith(
      phase: DownloadPhase.failed,
      errorKind: DownloadErrorKind.download,
      errorMessage: 'Download cancelled by user.',
    );
    _notify();
  }

  Future<void> _startDownload() async {
    _state = _state.copyWith(
      phase: DownloadPhase.downloading,
      errorKind: DownloadErrorKind.none,
      errorMessage: '',
    );
    _notify();

    try {
      await _manager.downloadModel(
        onProgress: _onProgress,
        tier: _state.tier,
      );
      // Navigate only when the model is actually ready; a cancelled or failed
      // download leaves the student on this screen with a Retry action.
      if (!_disposed && _manager.isReady) _markReady();
    } catch (e) {
      _setFailed(
        _state.progress >= 1.0
            ? DownloadErrorKind.load
            : DownloadErrorKind.download,
        e.toString(),
      );
    }
  }

  void _onProgress(double progress, int received, int total) {
    if (_disposed) return;
    final now = _clock();
    if (_lastSpeedCheck != null) {
      final elapsed = now.difference(_lastSpeedCheck!).inMilliseconds;
      if (elapsed >= 1000) {
        final bytesSinceLast = received - _lastSpeedBytes;
        _speedBytesPerSec = (bytesSinceLast / (elapsed / 1000)).round();
        _lastSpeedCheck = now;
        _lastSpeedBytes = received;
      }
    } else {
      _lastSpeedCheck = now;
      _lastSpeedBytes = received;
    }

    final remaining = total - received;
    _state = _state.copyWith(
      progress: progress,
      received: received,
      total: total,
      speedBytesPerSec: _speedBytesPerSec,
      etaSeconds:
          _speedBytesPerSec > 0 ? (remaining / _speedBytesPerSec).round() : 0,
    );
    _notify();
  }

  void _onStatus(ModelInfo info) {
    if (_disposed) return;
    var next = _state.copyWith(
      tier: info.tier,
      total: ModelConfig.expectedSizeBytesForTier(info.tier),
      progress: info.progress,
    );

    switch (info.status) {
      case ModelStatus.error:
      case ModelStatus.loadFailed:
      case ModelStatus.corrupted:
        final load = info.status == ModelStatus.loadFailed ||
            (info.status == ModelStatus.error && next.progress >= 1.0);
        next = next.copyWith(
          phase: DownloadPhase.failed,
          errorKind:
              load ? DownloadErrorKind.load : DownloadErrorKind.download,
          errorMessage: info.errorMessage ?? '',
        );
      case ModelStatus.unverified:
        // An installed file failed the startup trust check. Show why and
        // offer a one-time in-place verification.
        next = next.copyWith(
          phase: DownloadPhase.failed,
          errorKind: DownloadErrorKind.trust,
          errorMessage: info.errorMessage ?? '',
        );
      case ModelStatus.ready:
        _state = next;
        _markReady();
        return;
      case ModelStatus.downloading:
        next = next.copyWith(
          phase: DownloadPhase.downloading,
          errorKind: DownloadErrorKind.none,
          errorMessage: '',
        );
      default:
        break;
    }

    _state = next;
    _notify();
    // The verify action is only valid while the file keeps the exact catalog
    // size. Skip the stat while our own progress updates stream in.
    if (info.status == ModelStatus.unverified && !_state.isVerifying) {
      unawaited(_refreshCanVerify());
    }
  }

  Future<void> _refreshCanVerify() async {
    final canVerify = await _manager.canVerifyModel(_state.tier);
    if (_disposed || canVerify == _state.canVerify) return;
    _state = _state.copyWith(canVerify: canVerify);
    _notify();
  }

  Future<int?> _readPartialSize(ModelTier tier) async {
    final custom = _partialSize;
    if (custom != null) return custom(tier);
    final path = await ModelConfig.partialModelPathForTier(tier);
    final file = File(path);
    if (!await file.exists()) return null;
    return file.length();
  }

  void _markReady() {
    _state = _state.copyWith(phase: DownloadPhase.ready);
    _ready = true;
    _notify();
  }

  void _setFailed(DownloadErrorKind kind, String message) {
    _state = _state.copyWith(
      phase: DownloadPhase.failed,
      errorKind: kind,
      errorMessage: message,
    );
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    super.dispose();
  }
}
