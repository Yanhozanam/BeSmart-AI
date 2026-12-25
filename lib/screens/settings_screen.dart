import 'dart:io';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/material.dart';
import '../theme/app_tokens.dart';
import 'package:provider/provider.dart';
import '../config/model_config.dart';
import '../providers/chat_provider.dart';
import '../providers/locale_controller.dart';
import '../providers/model_provider.dart';
import '../services/model_service.dart';
import '../services/device_info.dart';
import '../services/storage_service.dart';
import '../l10n/app_localizations.dart';
import '../utils/size_formatter.dart';
import 'download_screen.dart';
import '../widgets/tier_card.dart';
import '../widgets/clear_chat_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    this.storage,
    this.detectDevice,
    this.downloadScreenBuilder,
  });

  /// Test seams. Production uses [StorageService], [DeviceInfo.detect] and
  /// [DownloadScreen].
  final StorageService? storage;
  final Future<DeviceInfo> Function()? detectDevice;
  final Widget Function()? downloadScreenBuilder;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final StorageService _storage;
  late String _language;
  late ModelTier _selectedTier;
  ModelTier? _debugInfoTier;
  Future<Map<String, String>>? _debugInfoFuture;

  @override
  void initState() {
    super.initState();
    _storage = widget.storage ?? StorageService();
    _language = _storage.getLanguage();
    _selectedTier = _storage.getModelTier();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      backgroundColor: AppTokens.cBg,
      appBar: AppBar(
        backgroundColor: AppTokens.cBg,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded,
              color: AppTokens.cText),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l10n.settingsTitle,
          style: TextStyle(
            color: AppTokens.cText,
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      body: Consumer<ModelProvider>(
        builder: (context, modelProvider, _) {
          if (_debugInfoTier != modelProvider.currentTier) {
            _debugInfoTier = modelProvider.currentTier;
            _debugInfoFuture = _getDebugInfo(modelProvider.currentTier);
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _buildSection(
                context,
                l10n.settingsLanguage,
                Icons.language_rounded,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildRadioTile(l10n.settingsEnglish, 'en'),
                    _buildRadioTile(l10n.settingsFrench, 'fr'),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildSection(
                context,
                l10n.settingsModelTier,
                Icons.memory_rounded,
                _buildTierOptions(modelProvider),
              ),
              const SizedBox(height: 16),
              _buildSection(
                context,
                l10n.settingsModelManagement,
                Icons.download_rounded,
                _buildModelManagement(modelProvider),
              ),
              const SizedBox(height: 16),
              _buildSection(
                context,
                l10n.settingsData,
                Icons.delete_outline_rounded,
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: _onClearChat,
                      icon: const Icon(Icons.delete_rounded,
                          color: AppTokens.cDanger, size: 20),
                      label: Text(
                        l10n.settingsClearChat,
                        style:
                            TextStyle(color: AppTokens.cDanger, fontSize: 15),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppTokens.cDanger),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ),
              ),
              // Shows a file path, so never in a release build.
              if (!kReleaseMode) ...[
              const SizedBox(height: 16),
              _buildSection(
                context,
                l10n.settingsDebugInfo,
                Icons.bug_report_rounded,
                FutureBuilder<Map<String, String>>(
                  future: _debugInfoFuture,
                  builder: (context, snapshot) {
                    if (!snapshot.hasData) {
                      return const SizedBox(
                        height: 20,
                        child: Center(
                            child: CircularProgressIndicator(strokeWidth: 2)),
                      );
                    }
                    final data = snapshot.data!;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: data.entries
                          .map((e) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 2),
                                child: Text(
                                  AppLocalizations.of(context)!
                                      .settingsDebugRow(e.key, e.value),
                                  style: const TextStyle(
                                    color: AppTokens.cTextMuted,
                                    fontSize: 12,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ))
                          .toList(),
                    );
                  },
                ),
              ),
              ],
              const SizedBox(height: 32),
              Center(
                child: Text(
                  l10n.settingsVersion,
                  style: TextStyle(
                    color: AppTokens.cTextMuted,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTierOptions(ModelProvider provider) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTierTile(ModelTier.lite, provider),
        const SizedBox(height: 8),
        _buildTierTile(ModelTier.standard, provider),
      ],
    );
  }

  Widget _buildTierTile(ModelTier tier, ModelProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    final lite = tier == ModelTier.lite;
    final isActive = tier == provider.currentTier &&
        provider.currentModel.status == ModelStatus.ready;
    return TierCard(
      icon: lite ? Icons.speed_rounded : Icons.psychology_rounded,
      name: lite ? l10n.settingsLiteTier : l10n.settingsStandardTier,
      sizeLine: l10n.settingsModelSize(
        lite ? ModelConfig.liteModelName : ModelConfig.stdModelName,
        ModelConfig.displaySizeForTier(tier),
      ),
      description: lite
          ? l10n.settingsLiteDescription
          : l10n.settingsStandardDescription,
      ram: lite ? l10n.settingsLiteRam : l10n.settingsStandardRam,
      storage: lite ? l10n.settingsLiteStorage : l10n.settingsStandardStorage,
      badge: isActive ? l10n.settingsActive : null,
      selected: _selectedTier == tier,
      onTap: () => _onTierChanged(tier, provider.currentTier),
    );
  }

  Widget _buildModelManagement(ModelProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    final model = provider.currentModel;
    final tier = provider.currentTier;

    if (model.status == ModelStatus.error ||
        model.status == ModelStatus.loadFailed ||
        model.status == ModelStatus.corrupted ||
        model.status == ModelStatus.unverified) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.error_rounded,
                  color: AppTokens.cDanger, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  model.status == ModelStatus.unverified
                      ? l10n.settingsCleanDownloadRequired
                      : l10n.settingsDownloadFailed,
                  style: const TextStyle(
                    color: AppTokens.cDanger,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => provider.download(),
              icon: const Icon(Icons.refresh_rounded,
                  color: AppTokens.cAccent, size: 20),
              label: Text(
                l10n.settingsRetryDownload,
                style: TextStyle(color: AppTokens.cAccent, fontSize: 15),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppTokens.cAccent),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      );
    }

    final isReady = model.status == ModelStatus.ready;
    final tierName =
        tier == ModelTier.lite ? l10n.settingsLite : l10n.settingsStandard;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isReady
                  ? Icons.check_circle_rounded
                  : Icons.cloud_download_rounded,
              color: isReady ? AppTokens.cAccent : AppTokens.cTextMuted,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              isReady
                  ? l10n.settingsModelReady(tierName)
                  : l10n.settingsModelNotDownloaded(tierName),
              style: TextStyle(
                color: isReady ? AppTokens.cAccent : AppTokens.cTextMuted,
                fontSize: 15,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: isReady
              ? OutlinedButton.icon(
                  onPressed: () => _onDeleteModel(tier, provider),
                  icon: const Icon(Icons.delete_outline_rounded,
                      color: AppTokens.cDanger, size: 20),
                  label: Text(
                    l10n.settingsDeleteModel,
                    style: TextStyle(color: AppTokens.cDanger, fontSize: 15),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppTokens.cDanger),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                )
              : FilledButton.icon(
                  onPressed: () => provider.download(),
                  icon: const Icon(Icons.download_rounded, size: 20),
                  label: Text(l10n.settingsDownloadModel,
                      style: const TextStyle(fontSize: 15)),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTokens.cAccent,
                    foregroundColor: AppTokens.cBg,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
        ),
      ],
    );
  }

  void _onLanguageChanged(String lang) {
    context.read<LocaleController>().setLanguage(lang);
    setState(() => _language = lang);
  }

  Future<void> _onTierChanged(ModelTier tier, ModelTier currentTier) async {
    if (tier == _selectedTier) return;

    final l10n = AppLocalizations.of(context)!;
    final tierName =
        tier == ModelTier.lite ? l10n.settingsLite : l10n.settingsStandard;
    final currentName = currentTier == ModelTier.lite
        ? l10n.settingsLite
        : l10n.settingsStandard;

    final flow = context.read<ModelProvider>().switchFlow;
    if (tier == ModelTier.standard &&
        await flow.needsResourceWarning(tier,
            detectDevice: widget.detectDevice)) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTokens.cSurface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            l10n.settingsResourceWarning,
            style: TextStyle(color: AppTokens.cText),
          ),
          content: Text(
            l10n.settingsResourceWarningMessage,
            style: TextStyle(color: AppTokens.cTextMuted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.chatCancel,
                  style: const TextStyle(color: AppTokens.cTextMuted)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.onboardingContinueButton,
                  style: const TextStyle(color: AppTokens.cAccent)),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.cSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          l10n.settingsSwitchModelTier,
          style: TextStyle(color: AppTokens.cText),
        ),
        content: Text(
          l10n.settingsSwitchConfirmation(
            ModelConfig.displaySizeForTier(currentTier),
            currentName,
            ModelConfig.displaySizeForTier(tier),
            tierName,
          ),
          style: const TextStyle(color: AppTokens.cTextMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.chatCancel,
                style: const TextStyle(color: AppTokens.cTextMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.settingsSwitchAction,
                style: const TextStyle(color: AppTokens.cAccent)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;

    final result = await flow.switchTier(tier);
    if (!mounted) return;

    if (result.refused) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppTokens.cSurface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            l10n.settingsDeleteModelInUse,
            style: TextStyle(color: AppTokens.cText),
          ),
          content: Text(
            l10n.settingsWaitForAnswer,
            style: TextStyle(color: AppTokens.cTextMuted),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.commonOK,
                  style: const TextStyle(color: AppTokens.cAccent)),
            ),
          ],
        ),
      );
      return;
    }

    setState(() => _selectedTier = tier);

    // A failed switch left the previous model live and deleted nothing, so the
    // download screen has to install the requested tier. The flow already did
    // that when the outcome said so.

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            widget.downloadScreenBuilder?.call() ?? const DownloadScreen(),
      ),
    );
  }

  Future<Map<String, String>> _getDebugInfo(ModelTier tier) async {
    final l10n = AppLocalizations.of(context)!;
    final modelPath = await ModelConfig.modelPathForTier(tier);
    final modelFile = File(modelPath);
    final exists = await modelFile.exists();
    final size = exists ? await modelFile.length() : 0;

    return {
      l10n.settingsDebugActiveTier: tier.name,
      l10n.settingsDebugModelPath: modelPath,
      l10n.settingsDebugFileExists: exists.toString(),
      l10n.settingsDebugFileSize:
          l10n.settingsDebugSizeValue(size, formatModelSize(size)),
      l10n.settingsDebugExpectedSize: l10n.settingsDebugSizeValue(
        ModelConfig.expectedSizeBytesForTier(tier),
        ModelConfig.displaySizeForTier(tier),
      ),
      l10n.settingsDebugMatchesSize:
          (exists && size >= ModelConfig.expectedSizeBytesForTier(tier) - 1024)
              .toString(),
    };
  }

  void _onDeleteModel(ModelTier tier, ModelProvider provider) {
    final l10n = AppLocalizations.of(context)!;
    final tierName =
        tier == ModelTier.lite ? l10n.settingsLite : l10n.settingsStandard;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTokens.cSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(l10n.settingsDeleteModel,
            style: const TextStyle(color: AppTokens.cText)),
        content: Text(
          l10n.settingsDeleteModelConfirmation(tierName),
          style: const TextStyle(color: AppTokens.cTextMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.chatCancel,
                style: const TextStyle(color: AppTokens.cTextMuted)),
          ),
          TextButton(
            onPressed: () async {
              final result = await provider.switchFlow.deleteModel();
              if (ctx.mounted) Navigator.pop(ctx);
              if (!mounted) return;
              if (result.failed) {
                await showDialog<void>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    backgroundColor: AppTokens.cSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: Text(
                      l10n.settingsDeleteFailed,
                      style: TextStyle(color: AppTokens.cText),
                    ),
                    content: Text(
                      l10n.settingsDeleteFailedMessage(
                          result.failures.join('\n')),
                      style: const TextStyle(color: AppTokens.cTextMuted),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx),
                        child: Text(
                          l10n.commonOK,
                          style: TextStyle(color: AppTokens.cAccent),
                        ),
                      ),
                    ],
                  ),
                );
                return;
              }
              if (!result.deleted) {
                await showDialog<void>(
                  context: context,
                  builder: (dialogCtx) => AlertDialog(
                    backgroundColor: AppTokens.cSurface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: Text(
                      l10n.settingsDeleteModelInUse,
                      style: TextStyle(color: AppTokens.cText),
                    ),
                    content: Text(
                      l10n.settingsDeleteModelBusyMessage,
                      style: TextStyle(color: AppTokens.cTextMuted),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx),
                        child: Text(
                          l10n.commonOK,
                          style: TextStyle(color: AppTokens.cAccent),
                        ),
                      ),
                    ],
                  ),
                );
              }
            },
            child: Text(l10n.chatDelete,
                style: const TextStyle(color: AppTokens.cDanger)),
          ),
        ],
      ),
    );
  }

  Widget _buildSection(
    BuildContext context,
    String title,
    IconData icon,
    Widget child,
  ) {
    return Card(
      color: AppTokens.cSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      shadowColor: AppTokens.cShadow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppTokens.cAccent, size: 20),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppTokens.cText,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _buildRadioTile(String label, String value) {
    final selected = _language == value;
    return InkWell(
      onTap: () => _onLanguageChanged(value),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: selected ? AppTokens.cAccent : AppTokens.cTextMuted,
              size: 20,
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                color:
                    selected ? AppTokens.cText : AppTokens.cTextMuted,
                fontSize: 15,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onClearChat() {
    final l10n = AppLocalizations.of(context)!;
    showClearChatDialog(
      context,
      title: l10n.settingsClearChat,
      message: l10n.settingsClearChatMessage,
      onConfirm: () => context.read<ChatProvider>().clearChat(),
    );
  }
}
