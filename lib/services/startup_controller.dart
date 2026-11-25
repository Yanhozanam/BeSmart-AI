import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/model_config.dart';
import 'model_manager.dart';

/// Owns the startup "taking longer than usual" hint.
///
/// This is a pure UI timer: it starts when the startup load starts and reports
/// [isSlow] if the manager is still [ModelStatus.notLoaded] after
/// [slowThreshold]. Any status change away from `notLoaded` clears the hint.
/// The manager still owns every model decision; this class only exposes time.
class StartupController extends ChangeNotifier {
  StartupController({
    required ModelManager manager,
    required Future<ModelTier> Function() resolveTier,
    Future<bool> Function(ModelTier tier)? reload,
    this.slowThreshold = const Duration(seconds: 20),
  })  : _manager = manager,
        _resolveTier = resolveTier,
        _reload = reload ?? ((tier) => manager.reloadModel(tier: tier)) {
    _manager.statusStream.listen(_onStatus);
  }

  final ModelManager _manager;
  final Future<ModelTier> Function() _resolveTier;
  final Future<bool> Function(ModelTier tier) _reload;
  final Duration slowThreshold;

  Timer? _timer;
  bool _running = false;
  bool _slow = false;
  bool _retrying = false;
  bool _disposed = false;

  /// True once the load has outlived [slowThreshold].
  bool get isSlow => _slow;

  /// True while [retry] is reloading, so the button cannot be tapped twice.
  bool get isRetrying => _retrying;

  /// Starts the hint window. Called once the startup load is about to begin.
  void start() {
    if (_running) return;
    _running = true;
    _armTimer();
  }

  void _armTimer() {
    _timer?.cancel();
    _timer = Timer(slowThreshold, () {
      _timer = null;
      if (_disposed || !_running) return;
      if (_manager.info.status != ModelStatus.notLoaded) return;
      _slow = true;
      notifyListeners();
    });
  }

  void _onStatus(ModelInfo info) {
    if (info.status != ModelStatus.notLoaded) {
      _timer?.cancel();
      _timer = null;
      if (_slow) {
        _slow = false;
        if (!_disposed) notifyListeners();
      }
      return;
    }
    // A fresh notLoaded phase (for example after a retry) gets a new window.
    if (_running && !_slow && _timer == null) _armTimer();
  }

  /// Reloads the model the startup load was using. The hint returns after
  /// another [slowThreshold] if the reload leaves the manager in `notLoaded`.
  Future<void> retry() async {
    if (_retrying || !_running) return;
    _retrying = true;
    if (!_disposed) notifyListeners();
    try {
      final tier = await _resolveTier();
      await _reload(tier);
    } finally {
      _retrying = false;
      if (!_disposed) notifyListeners();
    }
    if (_disposed || !_running) return;
    if (_manager.info.status == ModelStatus.notLoaded) {
      _slow = false;
      _armTimer();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}
