import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../config/model_config.dart';
import '../services/model_manager.dart'
    show ModelManager, ModelStatus, ModelInfo;
import '../theme/app_colors.dart';
import '../utils/size_formatter.dart';
import 'chat_screen.dart';

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({super.key});

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  double _progress = 0.0;
  int _received = 0;
  int _total = 0;
  bool _isDownloading = false;
  bool _hasError = false;
  String _errorMessage = '';
  bool _isLoadError = false;
  bool _isTrustError = false;
  StreamSubscription<ModelInfo>? _subscription;
  ModelTier _currentTier = ModelTier.standard;
  int _speedBytesPerSec = 0;
  int _etaSeconds = 0;
  DateTime? _lastSpeedCheck;
  int _lastSpeedBytes = 0;

  @override
  void initState() {
    super.initState();
    _subscription = ModelManager().statusStream.listen(_onStatusChange);
    _currentTier = ModelManager().info.tier;
    _total = ModelConfig.expectedSizeBytesForTier(_currentTier);
    _checkAndStart();
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  void _onStatusChange(ModelInfo info) {
    if (!mounted) return;
    setState(() {
      _currentTier = info.tier;
      _total = ModelConfig.expectedSizeBytesForTier(info.tier);
      _progress = info.progress;
      if (info.status == ModelStatus.error ||
          info.status == ModelStatus.loadFailed ||
          info.status == ModelStatus.corrupted) {
        _hasError = true;
        _isDownloading = false;
        _errorMessage = info.errorMessage ?? '';
        _isLoadError = info.status == ModelStatus.loadFailed ||
            (info.status == ModelStatus.error && _progress >= 1.0);
        _isTrustError = false;
      } else if (info.status == ModelStatus.unverified) {
        // An installed file failed the startup trust check. Show why and wait
        // for Retry instead of silently downloading 924 MB+ in the background.
        _isDownloading = false;
        _hasError = true;
        _errorMessage = info.errorMessage ?? '';
        _isLoadError = false;
        _isTrustError = true;
      } else if (info.status == ModelStatus.ready) {
        _isDownloading = false;
        _navigateToChat();
      } else if (info.status == ModelStatus.downloading) {
        _isDownloading = true;
        _hasError = false;
        _errorMessage = '';
        _isLoadError = false;
      }
    });
  }

  Future<void> _checkAndStart() async {
    if (ModelManager().isReady) {
      _navigateToChat();
      return;
    }

    final info = ModelManager().info;
    if (info.status == ModelStatus.unverified) {
      setState(() {
        _hasError = true;
        _errorMessage = info.errorMessage ?? '';
        _isTrustError = true;
      });
      return;
    }

    final partialPath = await ModelConfig.partialModelPathForTier(_currentTier);
    final partialFile = File(partialPath);

    if (await partialFile.exists()) {
      final partialSize = await partialFile.length();
      setState(() {
        _received = partialSize;
        _progress = (partialSize / _total).clamp(0.0, 1.0);
      });
    }

    await _startDownload();
  }

  Future<void> _startDownload() async {
    setState(() {
      _isDownloading = true;
      _hasError = false;
      _errorMessage = '';
      _isLoadError = false;
      _isTrustError = false;
    });

    try {
      await ModelManager().downloadModel(
        onProgress: (progress, received, total) {
          if (mounted) {
            setState(() {
              final now = DateTime.now();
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

              _progress = progress;
              _received = received;
              _total = total;

              final remaining = total - received;
              _etaSeconds = _speedBytesPerSec > 0
                  ? (remaining / _speedBytesPerSec).round()
                  : 0;
            });
          }
        },
        tier: _currentTier,
      );
      // Navigate only when the model is actually ready; a cancelled or failed
      // download must leave the student on this screen with a Retry action.
      if (mounted && ModelManager().isReady) {
        _navigateToChat();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _hasError = true;
          _errorMessage = e.toString();
          _isLoadError = _progress >= 1.0;
          _isTrustError = false;
        });
      }
    }
  }

  void _onRetry() {
    _startDownload();
  }

  void _onCancel() {
    ModelManager().cancelDownload();
    setState(() {
      _isDownloading = false;
      _hasError = true;
      _errorMessage = 'Download cancelled by user.';
      _isTrustError = false;
    });
  }

  bool _navigated = false;

  void _navigateToChat() {
    if (!mounted || _navigated) return;
    _navigated = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const ChatScreen()),
    );
  }

  void _skipToChat() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const ChatScreen()),
    );
  }

  String _formatSpeed(int bytesPerSec) {
    if (bytesPerSec >= 1048576) {
      return '${(bytesPerSec / 1048576).toStringAsFixed(1)} MB/s';
    } else if (bytesPerSec >= 1024) {
      return '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
    }
    return '$bytesPerSec B/s';
  }

  String _formatDuration(int seconds) {
    if (seconds >= 3600) {
      final h = seconds ~/ 3600;
      final m = (seconds % 3600) ~/ 60;
      return '${h}h ${m}m';
    } else if (seconds >= 60) {
      final m = seconds ~/ 60;
      final s = seconds % 60;
      return '${m}m ${s}s';
    }
    return '${seconds}s';
  }

  String _formatError(String msg) {
    var clean = msg;
    if (clean.startsWith('Exception: ')) {
      clean = clean.substring(11);
    }
    if (clean.startsWith('ArgumentError: ')) {
      clean = clean.substring(15);
    }
    return clean;
  }

  @override
  Widget build(BuildContext context) {
    final tierName = _currentTier == ModelTier.lite ? 'Lite' : 'Standard';
    final modelName = _currentTier == ModelTier.lite
        ? ModelConfig.liteModelName
        : ModelConfig.stdModelName;
    final isLargeDownload = _currentTier == ModelTier.standard;

    return PopScope(
      canPop: !_isDownloading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isDownloading) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: AppColors.surface,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: const Text('Cancel download?', style: TextStyle(color: AppColors.textPrimary)),
              content: const Text('The download will be cancelled and you can retry later.', style: TextStyle(color: AppColors.textSecondary)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Keep downloading', style: TextStyle(color: AppColors.primary)),
                ),
                TextButton(
                  onPressed: () {
                    ModelManager().cancelDownload();
                    Navigator.pop(ctx);
                    Navigator.pop(context);
                  },
                  child: const Text('Cancel', style: TextStyle(color: AppColors.errorText)),
                ),
              ],
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Spacer(flex: 2),
                // Mascot
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: _hasError ? AppColors.errorBg : AppColors.mascotBadgeBg,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    size: 40,
                    color: _hasError ? AppColors.errorText : AppColors.mascotBadgeIcon,
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Setting up BeSmart',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                _buildStatusText(tierName, modelName, isLargeDownload),
                const SizedBox(height: 40),
                if (_isDownloading || _progress > 0) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _isLoadError ? 1.0 : _progress,
                      minHeight: 12,
                      backgroundColor: AppColors.progressTrack,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        _isLoadError ? AppColors.errorText : AppColors.primary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '${formatModelSize(_received)} / ${formatModelSize(_total)}',
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${(_progress * 100).toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _isLoadError ? AppColors.errorText : AppColors.primary,
                    ),
                  ),
                  if (_isDownloading && _speedBytesPerSec > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      _formatSpeed(_speedBytesPerSec) +
                          (_etaSeconds > 0 ? ' • ${_formatDuration(_etaSeconds)} left' : ''),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ],
                  if (_isDownloading) ...[
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _onCancel,
                      icon: const Icon(Icons.stop_rounded, size: 18),
                      label: const Text('Cancel'),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppColors.errorText.withValues(alpha: 0.5)),
                        foregroundColor: AppColors.errorText,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                      ),
                    ),
                  ],
                ],
                if (_hasError) ...[
                  const SizedBox(height: 24),
                  _buildErrorMessage(),
                ],
                const Spacer(flex: 3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusText(String tierName, String modelName, bool isLargeDownload) {
    if (_hasError && _isLoadError) {
      return const Text(
        'Model downloaded but could not be loaded.\n'
        'Your device may not have enough memory.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
      );
    }
    if (_hasError && _isTrustError) {
      return const Text(
        'The installed model failed its integrity check.\n'
        'Tap Retry to download a clean copy.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
      );
    }
    if (_hasError) {
      return const Text(
        'Download interrupted.\nTap Retry to try again.',
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
      );
    }
    if (_isDownloading) {
      return Column(
        children: [
          const Text(
            'Please wait, BeSmart is getting ready.\n'
            'Make sure you\'re connected to good WiFi.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
          ),
          if (isLargeDownload) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.warningBg,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Large download (~${ModelConfig.displaySizeForTier(_currentTier)}). '
                'WiFi strongly recommended.',
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.warningText,
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      );
    }
    return const Text(
      'Preparing your AI model...\n'
      'Make sure you\'re connected to good WiFi.',
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
    );
  }

  Widget _buildErrorMessage() {
    final display = _formatError(_errorMessage);

    return Column(
      children: [
        if (display.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.errorBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.errorText.withValues(alpha: 0.3)),
            ),
            child: Text(
              display,
              style: const TextStyle(
                color: AppColors.errorText,
                fontSize: 12,
                fontFamily: 'monospace',
              ),
              textAlign: TextAlign.center,
            ),
          ),
        const SizedBox(height: 24),
        if (_isLoadError) ...[
          FilledButton.icon(
            onPressed: _isDownloading ? null : _onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.background,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _isDownloading ? null : _skipToChat,
            icon: const Icon(Icons.chat_rounded),
            label: const Text('Continue with Mock AI'),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppColors.divider),
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
              foregroundColor: AppColors.textSecondary,
            ),
          ),
        ] else ...[
          FilledButton.icon(
            onPressed: _isDownloading ? null : _onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.background,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
            ),
          ),
        ],
      ],
    );
  }
}