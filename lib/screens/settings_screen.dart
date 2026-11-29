import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/model_config.dart';
import '../providers/chat_provider.dart';
import '../providers/locale_controller.dart';
import '../providers/model_provider.dart';
import '../services/model_service.dart';
import '../services/device_info.dart';
import '../services/storage_service.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_colors.dart';
import '../utils/size_formatter.dart';
import 'download_screen.dart';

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
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded,
              color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          l10n.settingsTitle,
          style: TextStyle(
            color: AppColors.textPrimary,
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
                          color: AppColors.errorText, size: 20),
                      label: Text(
                        l10n.settingsClearChat,
                        style:
                            TextStyle(color: AppColors.errorText, fontSize: 15),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.errorText),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ),
              ),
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
                                    color: AppColors.textSecondary,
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
              const SizedBox(height: 32),
              Center(
                child: Text(
                  l10n.settingsVersion,
                  style: TextStyle(
                    color: AppColors.textSecondary,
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
    final isSelected = _selectedTier == tier;
    final modelName = tier == ModelTier.lite
        ? ModelConfig.liteModelName
        : ModelConfig.stdModelName;
    final size = ModelConfig.displaySizeForTier(tier);
    final ramReq = tier == ModelTier.lite
        ? l10n.settingsLiteRam
        : l10n.settingsStandardRam;
    final storageReq = tier == ModelTier.lite
        ? l10n.settingsLiteStorage
        : l10n.settingsStandardStorage;
    final isActive = tier == provider.currentTier &&
        provider.currentModel.status == ModelStatus.ready;

    return GestureDetector(
      onTap: () => _onTierChanged(tier, provider.currentTier),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryDim : AppColors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppColors.primary : AppColors.divider,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSelected
                    ? AppColors.primary.withValues(alpha: 0.2)
                    : AppColors.primaryDim,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                tier == ModelTier.lite
                    ? Icons.speed_rounded
                    : Icons.psychology_rounded,
                color: isSelected ? AppColors.primary : AppColors.textSecondary,
                size: 24,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        tier == ModelTier.lite
                            ? l10n.settingsLiteTier
                            : l10n.settingsStandardTier,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: isSelected
                              ? AppColors.primary
                              : AppColors.textPrimary,
                        ),
                      ),
                      if (isActive) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            l10n.settingsActive,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    l10n.settingsModelSize(modelName, size),
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _getTierDescription(tier),
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.memory_rounded,
                              size: 13, color: AppColors.textSecondary),
                          const SizedBox(width: 4),
                          Text(ramReq,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary)),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.storage_rounded,
                              size: 13, color: AppColors.textSecondary),
                          const SizedBox(width: 4),
                          Text(storageReq,
                              style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textSecondary)),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Icon(
              isSelected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              color: isSelected ? AppColors.primary : AppColors.textSecondary,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }

  String _getTierDescription(ModelTier tier) {
    final l10n = AppLocalizations.of(context)!;
    if (tier == ModelTier.lite) {
      return l10n.settingsLiteDescription;
    } else {
      return l10n.settingsStandardDescription;
    }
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
                  color: AppColors.errorText, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  model.status == ModelStatus.unverified
                      ? l10n.settingsCleanDownloadRequired
                      : l10n.settingsDownloadFailed,
                  style: const TextStyle(
                    color: AppColors.errorText,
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
                  color: AppColors.primary, size: 20),
              label: Text(
                l10n.settingsRetryDownload,
                style: TextStyle(color: AppColors.primary, fontSize: 15),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppColors.primary),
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
              color: isReady ? AppColors.primary : AppColors.textSecondary,
              size: 20,
            ),
            const SizedBox(width: 8),
            Text(
              isReady
                  ? l10n.settingsModelReady(tierName)
                  : l10n.settingsModelNotDownloaded(tierName),
              style: TextStyle(
                color: isReady ? AppColors.primary : AppColors.textSecondary,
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
                      color: AppColors.errorText, size: 20),
                  label: Text(
                    l10n.settingsDeleteModel,
                    style: TextStyle(color: AppColors.errorText, fontSize: 15),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.errorText),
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
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.background,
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
          backgroundColor: AppColors.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            l10n.settingsResourceWarning,
            style: TextStyle(color: AppColors.textPrimary),
          ),
          content: Text(
            l10n.settingsResourceWarningMessage,
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(l10n.chatCancel,
                  style: const TextStyle(color: AppColors.textSecondary)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(l10n.onboardingContinueButton,
                  style: const TextStyle(color: AppColors.primary)),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          l10n.settingsSwitchModelTier,
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          l10n.settingsSwitchConfirmation(
            ModelConfig.displaySizeForTier(currentTier),
            currentName,
            ModelConfig.displaySizeForTier(tier),
            tierName,
          ),
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.chatCancel,
                style: const TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.settingsSwitchAction,
                style: const TextStyle(color: AppColors.primary)),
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
          backgroundColor: AppColors.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text(
            l10n.settingsDeleteModelInUse,
            style: TextStyle(color: AppColors.textPrimary),
          ),
          content: Text(
            l10n.settingsWaitForAnswer,
            style: TextStyle(color: AppColors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.commonOK,
                  style: const TextStyle(color: AppColors.primary)),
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
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(l10n.settingsDeleteModel,
            style: const TextStyle(color: AppColors.textPrimary)),
        content: Text(
          l10n.settingsDeleteModelConfirmation(tierName),
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.chatCancel,
                style: const TextStyle(color: AppColors.textSecondary)),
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
                    backgroundColor: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: Text(
                      l10n.settingsDeleteFailed,
                      style: TextStyle(color: AppColors.textPrimary),
                    ),
                    content: Text(
                      l10n.settingsDeleteFailedMessage(
                          result.failures.join('\n')),
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx),
                        child: Text(
                          l10n.commonOK,
                          style: TextStyle(color: AppColors.primary),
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
                    backgroundColor: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    title: Text(
                      l10n.settingsDeleteModelInUse,
                      style: TextStyle(color: AppColors.textPrimary),
                    ),
                    content: Text(
                      l10n.settingsDeleteModelBusyMessage,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialogCtx),
                        child: Text(
                          l10n.commonOK,
                          style: TextStyle(color: AppColors.primary),
                        ),
                      ),
                    ],
                  ),
                );
              }
            },
            child: Text(l10n.chatDelete,
                style: const TextStyle(color: AppColors.errorText)),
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
      color: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 0,
      shadowColor: AppColors.cardShadow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: AppColors.primary, size: 20),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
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
              color: selected ? AppColors.primary : AppColors.textSecondary,
              size: 20,
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                color:
                    selected ? AppColors.textPrimary : AppColors.textSecondary,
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
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(l10n.settingsClearChat,
            style: const TextStyle(color: AppColors.textPrimary)),
        content: Text(
          l10n.settingsClearChatMessage,
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.chatCancel,
                style: const TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () {
              context.read<ChatProvider>().clearChat();
              Navigator.pop(ctx);
            },
            child: Text(l10n.chatClear,
                style: const TextStyle(color: AppColors.errorText)),
          ),
        ],
      ),
    );
  }
}
