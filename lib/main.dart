import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'l10n/app_localizations.dart';
import 'config/model_config.dart';
import 'providers/chat_provider.dart';
import 'providers/model_provider.dart';
import 'services/cache_manager.dart';
import 'services/device_info.dart';
import 'services/model_manager.dart';
import 'services/model_service.dart';
import 'services/startup_controller.dart';
import 'services/storage_service.dart';
import 'screens/chat_screen.dart';
import 'screens/download_screen.dart';
import 'screens/onboarding_screen.dart';
import 'theme/app_theme.dart';
import 'utils/debug_logger.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final storage = StorageService();
  await storage.init();

  await CacheManager().cleanOnStartup();

  await DebugLogger().init();

  // The model load is started from the widget tree (see [_AppEntry]), after
  // the first frame is scheduled, so startup never blocks on the native
  // backend.
  runApp(const BeSmartAIApp());
}

class BeSmartAIApp extends StatelessWidget {
  const BeSmartAIApp({
    super.key,
    this.storage,
    this.modelManager,
    this.startupSlowThreshold = const Duration(seconds: 20),
  });

  /// Test seams. Production uses the [StorageService] and [ModelManager]
  /// singletons.
  final StorageService? storage;
  final ModelManager? modelManager;

  /// How long the startup load may stay in `notLoaded` before the loading
  /// screen offers the "taking longer than usual" hint and Retry.
  final Duration startupSlowThreshold;

  @override
  Widget build(BuildContext context) {
    // StorageService is initialized once in main(); this singleton is safe to
    // read during rebuilds but must never be re-initialized here.
    final storage = this.storage ?? StorageService();

    return MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => ChatProvider(
            storage: storage,
            modelManager: modelManager,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => ModelProvider(
            service: ModelService(manager: modelManager),
          ),
        ),
      ],
      child: ValueListenableBuilder<String>(
        valueListenable: _LanguageNotifier(storage),
        builder: (context, localeStr, _) {
          return MaterialApp(
            title: 'BeSmart',
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [
              Locale('en'),
              Locale('fr'),
            ],
            locale: Locale(localeStr),
            home: _AppEntry(
              storage: storage,
              manager: modelManager ?? ModelManager(),
              slowThreshold: startupSlowThreshold,
            ),
          );
        },
      ),
    );
  }
}

class _LanguageNotifier extends ValueNotifier<String> {
  _LanguageNotifier(StorageService storage) : super(storage.getLanguage()) {
    _listenForChanges(storage);
  }

  Future<void> _listenForChanges(StorageService storage) async {
    // This is a simple polling approach - in a real app you might use a stream
    // For now, we just set the initial value
  }
}

class _AppEntry extends StatefulWidget {
  const _AppEntry({
    required this.storage,
    required this.manager,
    required this.slowThreshold,
  });

  final StorageService storage;
  final ModelManager manager;
  final Duration slowThreshold;

  @override
  State<_AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<_AppEntry> {
  late final StartupController _startup;

  @override
  void initState() {
    super.initState();
    _startup = StartupController(
      manager: widget.manager,
      resolveTier: _resolveStartupTier,
      slowThreshold: widget.slowThreshold,
    );
    if (widget.storage.getOnboardingDone()) {
      // Deliberately not awaited: the first frame is already being built and
      // the load reports through the manager's status stream.
      unawaited(_startModel());
    }
  }

  @override
  void dispose() {
    _startup.dispose();
    super.dispose();
  }

  Future<ModelTier> _resolveStartupTier() async {
    // Respect the user's saved tier, but never load Standard on a 4 GB device.
    var tier = widget.storage.getModelTier();
    if (tier == ModelTier.standard) {
      final device = await DeviceInfo.detect();
      if (device.recommendedModelTier == 'lite') {
        tier = ModelTier.lite;
      }
    }
    return tier;
  }

  Future<void> _startModel() async {
    // Resolve synchronously when no device probe is needed, so the first
    // frame already sees `notLoaded` (the loading screen) instead of `missing`.
    var tier = widget.storage.getModelTier();
    if (tier == ModelTier.standard) {
      tier = await _resolveStartupTier();
    }
    _startup.start();
    await widget.manager.initialize(tier: tier);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.storage.getOnboardingDone()) {
      return const OnboardingScreen();
    }

    return ListenableBuilder(
      listenable: _startup,
      builder: (context, _) {
        return StreamBuilder<ModelInfo>(
          stream: widget.manager.statusStream,
          initialData: widget.manager.info,
          builder: (context, snapshot) {
            final status = snapshot.data?.status ?? widget.manager.info.status;
            if (status == ModelStatus.notLoaded) {
              return _StartupLoadingScreen(
                isSlow: _startup.isSlow,
                isRetrying: _startup.isRetrying,
                onRetry: _startup.retry,
              );
            }
            if (status == ModelStatus.ready) {
              return const ChatScreen();
            }
            return const DownloadScreen();
          },
        );
      },
    );
  }
}

/// Shown only while the startup load is in flight.
class _StartupLoadingScreen extends StatelessWidget {
  const _StartupLoadingScreen({
    this.isSlow = false,
    this.isRetrying = false,
    this.onRetry,
  });

  final bool isSlow;
  final bool isRetrying;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            const Text('Getting BeSmart ready…'),
            if (isSlow) ...[
              const SizedBox(height: 16),
              const Text('Taking longer than usual'),
              const SizedBox(height: 8),
              TextButton(
                onPressed: isRetrying ? null : onRetry,
                child: const Text('Retry'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
