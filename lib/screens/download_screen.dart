import 'dart:async';
import 'package:flutter/material.dart';
import '../theme/app_tokens.dart';
import '../config/model_config.dart';
import '../l10n/app_localizations.dart';
import '../services/download_api.dart';
import '../services/download_controller.dart';
import '../services/model_manager.dart' show ModelManager;
import '../utils/size_formatter.dart';
import '../widgets/pip.dart';
import '../widgets/state_card.dart';
import 'chat_screen.dart';

class DownloadScreen extends StatefulWidget {
  const DownloadScreen({super.key, this.manager, this.partialSize});

  /// Test seams. Production uses the [ModelManager] singleton and the
  /// `.part` file on disk.
  final DownloadApi? manager;
  final Future<int?> Function(ModelTier tier)? partialSize;

  @override
  State<DownloadScreen> createState() => _DownloadScreenState();
}

class _DownloadScreenState extends State<DownloadScreen> {
  late final DownloadController _controller;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _controller = DownloadController(
      manager: widget.manager,
      partialSize: widget.partialSize,
    );
    _controller.addListener(_onControllerChanged);
    unawaited(_controller.start());
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    if (_controller.consumeReady()) {
      _navigateToChat();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  void _navigateToChat() {
    if (!mounted || _navigated) return;
    _navigated = true;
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

  @override
  Widget build(BuildContext context) {
    final state = _controller.state;
    final tierName = state.tier == ModelTier.lite ? 'Lite' : 'Standard';
    final modelName = state.tier == ModelTier.lite
        ? ModelConfig.liteModelName
        : ModelConfig.stdModelName;
    final isLargeDownload = state.tier == ModelTier.standard;

    return PopScope(
      canPop: !state.isDownloading,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && state.isDownloading) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: AppTokens.cSurface,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: Text(AppLocalizations.of(context)!.downloadCancelDownload,
                  style: const TextStyle(color: AppTokens.cText)),
              content: Text(
                  AppLocalizations.of(context)!.downloadCancelDownloadMessage,
                  style: const TextStyle(color: AppTokens.cTextMuted)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(
                      AppLocalizations.of(context)!.downloadKeepDownloading,
                      style: const TextStyle(color: AppTokens.cAccent)),
                ),
                TextButton(
                  onPressed: () {
                    unawaited(_controller.cancel());
                    Navigator.pop(ctx);
                    Navigator.pop(context);
                  },
                  child: Text(AppLocalizations.of(context)!.downloadCancel,
                      style: const TextStyle(color: AppTokens.cDanger)),
                ),
              ],
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: AppTokens.cBg,
        body: SafeArea(
          child: StateCard(
            pip: state.hasError
                ? PipState.oops
                : (state.isVerifying ? PipState.wake : PipState.idle),
            title: AppLocalizations.of(context)!.downloadSettingUp,
            body: _buildStatusText(
              state,
              tierName,
              modelName,
              isLargeDownload,
            ),
            children: [
              if (state.isDownloading ||
                  state.isVerifying ||
                  state.progress > 0) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(
                    value: state.isLoadError ? 1.0 : state.progress,
                    minHeight: 12,
                    backgroundColor: AppTokens.cSurfaceAlt,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      state.isLoadError
                          ? AppTokens.cDanger
                          : AppTokens.cAccent,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  AppLocalizations.of(context)!.downloadProgressSize(
                    formatModelSize(state.received),
                    formatModelSize(state.total),
                  ),
                  style: const TextStyle(
                    fontSize: 14,
                    color: AppTokens.cTextMuted,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  AppLocalizations.of(context)!.downloadProgressPercent(
                    (state.progress * 100).toStringAsFixed(1),
                  ),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: state.isLoadError
                        ? AppTokens.cDanger
                        : AppTokens.cAccent,
                  ),
                ),
                if (state.isDownloading && state.speedBytesPerSec > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    _formatSpeed(state.speedBytesPerSec) +
                        (state.etaSeconds > 0
                            ? ' • ${_formatDuration(state.etaSeconds)}'
                            : ''),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.cTextMuted,
                    ),
                  ),
                ],
                if (state.isDownloading || state.isVerifying) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: () => _controller.cancel(),
                    icon: const Icon(Icons.stop_rounded, size: 18),
                    label: Text(
                      state.isVerifying
                          ? AppLocalizations.of(context)!
                              .downloadCancelVerification
                          : AppLocalizations.of(context)!.downloadCancel,
                    ),
                  ),
                ],
              ],
              if (state.hasError) ...[
                const SizedBox(height: 24),
                // No raw exception text or file paths are ever shown here.
                DownloadErrorActions(
                  isLoadError: state.isLoadError,
                  isDownloading: state.isDownloading,
                  isVerifying: state.isVerifying,
                  isTrustError: state.isTrustError,
                  canVerify: state.canVerify,
                  onRetry: _controller.retry,
                  onVerify: _controller.verify,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusText(
    DownloadViewState state,
    String tierName,
    String modelName,
    bool isLargeDownload,
  ) {
    if (state.isVerifying) {
      return Text(
        AppLocalizations.of(context)!.downloadVerifying,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
      );
    }
    if (state.hasError && state.errorMessage.contains('low_storage')) {
      return Text(
        AppLocalizations.of(context)!.downloadLowStorage,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
      );
    }
    if (state.hasError && state.isLoadError) {
      return Text(
        AppLocalizations.of(context)!.downloadLoadFailed,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
      );
    }
    if (state.hasError && state.isTrustError) {
      return Text(
        AppLocalizations.of(context)!.downloadIntegrityFailed,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
      );
    }
    if (state.hasError) {
      return Text(
        AppLocalizations.of(context)!.downloadInterrupted,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
      );
    }
    if (state.isDownloading) {
      return Column(
        children: [
          Text(
            AppLocalizations.of(context)!.downloadPleaseWait,
            textAlign: TextAlign.center,
            style:
                const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
          ),
          if (isLargeDownload) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppTokens.cWarnSoft,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                AppLocalizations.of(context)!.downloadLargeDownload(
                  ModelConfig.displaySizeForTier(state.tier),
                ),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTokens.cWarn,
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      );
    }
    return Text(
      AppLocalizations.of(context)!.downloadPreparingModel,
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 14, color: AppTokens.cTextMuted),
    );
  }
}

/// The actions offered after a download or load failure.
///
/// Extracted so the load-error branch (the one that used to offer a mock
/// fallback) can be rendered directly in a widget test.
class DownloadErrorActions extends StatelessWidget {
  const DownloadErrorActions({
    super.key,
    required this.isLoadError,
    required this.isDownloading,
    required this.isVerifying,
    required this.isTrustError,
    required this.canVerify,
    required this.onRetry,
    required this.onVerify,
  });

  final bool isLoadError;
  final bool isDownloading;
  final bool isVerifying;
  final bool isTrustError;
  final bool canVerify;
  final VoidCallback onRetry;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    if (isLoadError) {
      return Column(
        children: [
          FilledButton.icon(
            onPressed: isDownloading ? null : onRetry,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(AppLocalizations.of(context)!.downloadRetryButton),
            style: FilledButton.styleFrom(
              backgroundColor: AppTokens.cAccent,
              foregroundColor: AppTokens.cBg,
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
            ),
          ),
        ],
      );
    }
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 12,
      runSpacing: 12,
      children: [
        FilledButton.icon(
          onPressed: isDownloading || isVerifying ? null : onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: Text(AppLocalizations.of(context)!.downloadRetryButton),
          style: FilledButton.styleFrom(
            backgroundColor: AppTokens.cAccent,
            foregroundColor: AppTokens.cBg,
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
          ),
        ),
        // Only an unverified state with an exact-size file can be
        // checked in place; everything else still needs a download.
        if (isTrustError && canVerify)
          OutlinedButton.icon(
            onPressed: isDownloading || isVerifying ? null : onVerify,
            icon: const Icon(Icons.fact_check_rounded),
            label: Text(AppLocalizations.of(context)!.downloadVerifyExisting),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: AppTokens.cBorder),
              foregroundColor: AppTokens.cAccent,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            ),
          ),
      ],
    );
  }
}
