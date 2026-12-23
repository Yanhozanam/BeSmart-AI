import 'package:flutter/material.dart';
import '../config/model_config.dart';
import '../services/device_info.dart';
import '../services/model_manager.dart';
import '../services/onboarding_controller.dart';
import '../services/storage_service.dart';
import '../theme/app_colors.dart';
import '../l10n/app_localizations.dart';
import 'chat_screen.dart';
import 'download_screen.dart';
import '../widgets/tier_card.dart';

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    this.detectDevice,
    this.storage,
    this.modelManager,
  });

  /// Test seams. Production uses [DeviceInfo.detect], [StorageService] and
  /// [ModelManager].
  final Future<DeviceInfo> Function()? detectDevice;
  final StorageService? storage;
  final ModelManager? modelManager;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final OnboardingController _controller;
  final PageController _pageController = PageController();
  int _currentPage = 0;

  @override
  void initState() {
    super.initState();
    _controller = OnboardingController(
      storage: widget.storage,
      modelManager: widget.modelManager,
      detectDevice: widget.detectDevice,
    );
    _controller.check();
  }

  @override
  void dispose() {
    _controller.dispose();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        if (_controller.isChecking) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return _buildContent(context);
      },
    );
  }

  Widget _buildContent(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 2),
              // Carousel
              Expanded(
                child: PageView(
                  controller: _pageController,
                  onPageChanged: (page) => setState(() => _currentPage = page),
                  children: [
                    _scrollablePage(_buildWhyOfflinePage()),
                    _scrollablePage(_buildHowItWorksPage()),
                    _scrollablePage(_buildChooseModelPage()),
                  ],
                ),
              ),
              const Spacer(flex: 1),
              // Page dots
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(3, (index) {
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: _currentPage == index ? 24 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _currentPage == index
                          ? AppColors.primary
                          : AppColors.divider,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 24),
              // Bottom buttons
              if (_currentPage < 2)
                FilledButton(
                  onPressed: () => _pageController.nextPage(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeOut,
                  ),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.background,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(AppLocalizations.of(context)!.onboardingNext),
                )
              else ...[
                // Download size warning
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warningBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: AppColors.warningText.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.wifi_rounded,
                          size: 18, color: AppColors.warningText),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _controller.selectedTier == ModelTier.lite
                              ? '~${ModelConfig.displaySizeForTier(_controller.selectedTier)} download. WiFi recommended.'
                              : '~${ModelConfig.displaySizeForTier(_controller.selectedTier)} download. WiFi strongly recommended.',
                          style: const TextStyle(
                              fontSize: 13, color: AppColors.warningText),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _onContinue,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.background,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                      AppLocalizations.of(context)!.onboardingContinueButton),
                ),
              ],
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  /// Wraps a carousel page so short screens scroll instead of overflowing.
  /// Content stays vertically centered when it fits.
  Widget _scrollablePage(Widget child) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: child,
          ),
        );
      },
    );
  }

  Widget _buildWhyOfflinePage() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: AppColors.mascotBadgeBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Icon(
            Icons.flight_takeoff_rounded,
            size: 40,
            color: AppColors.mascotBadgeIcon,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          AppLocalizations.of(context)!.onboardingWorksOffline,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          AppLocalizations.of(context)!.onboardingNoProblem,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            color: AppColors.textSecondary,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildHowItWorksPage() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: AppColors.mascotBadgeBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Icon(
            Icons.security_rounded,
            size: 40,
            color: AppColors.mascotBadgeIcon,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          AppLocalizations.of(context)!.onboardingDataStaysPrivate,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          AppLocalizations.of(context)!.onboardingAllAIProcessing,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            color: AppColors.textSecondary,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildChooseModelPage() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 80,
          height: 80,
          decoration: BoxDecoration(
            color: AppColors.mascotBadgeBg,
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Icon(
            Icons.psychology_rounded,
            size: 40,
            color: AppColors.mascotBadgeIcon,
          ),
        ),
        const SizedBox(height: 24),
        Text(
          AppLocalizations.of(context)!.onboardingChooseModel,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          AppLocalizations.of(context)!.onboardingPickModelSize,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 14,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 20),
        _tierCard(ModelTier.lite),
        const SizedBox(height: 12),
        _tierCard(ModelTier.standard),
        if (!_controller.canRunStandard) ...[
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              AppLocalizations.of(context)!.onboardingStandardRequires,
              style:
                  const TextStyle(color: AppColors.warningText, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
  }

  Widget _tierCard(ModelTier tier) {
    final l10n = AppLocalizations.of(context)!;
    final lite = tier == ModelTier.lite;
    return TierCard(
      icon: lite ? Icons.speed_rounded : Icons.psychology_rounded,
      name: lite ? l10n.onboardingLiteTier : l10n.onboardingStandardTier,
      sizeLine: l10n.onboardingModelSize(
        lite ? ModelConfig.liteModelName : ModelConfig.stdModelName,
        ModelConfig.displaySizeForTier(tier),
      ),
      description: lite
          ? l10n.settingsLiteDescription
          : l10n.settingsStandardDescription,
      ram: lite ? l10n.settingsLiteRam : l10n.settingsStandardRam,
      storage: lite ? l10n.settingsLiteStorage : l10n.settingsStandardStorage,
      badge: tier == _controller.recommendedTier
          ? l10n.onboardingRecommended
          : null,
      selected: _controller.selectedTier == tier,
      onTap: () => _controller.selectTier(tier),
    );
  }

  Future<void> _onContinue() async {
    final goToChat = await _controller.finish();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => goToChat ? const ChatScreen() : const DownloadScreen(),
      ),
    );
  }
}
