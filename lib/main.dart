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
  const BeSmartAIApp({super.key, this.storage, this.modelManager});

  /// Test seams. Production uses the [StorageService] and [ModelManager]
  /// singletons.
  final StorageService? storage;
  final ModelManager? modelManager;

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
  const _AppEntry({required this.storage, required this.manager});

  final StorageService storage;
  final ModelManager manager;

  @override
  State<_AppEntry> createState() => _AppEntryState();
}

class _AppEntryState extends State<_AppEntry> {
  @override
  void initState() {
    super.initState();
    if (widget.storage.getOnboardingDone()) {
      // Deliberately not awaited: the first frame is already being built and
      // the load reports through the manager's status stream.
      unawaited(_startModel());
    }
  }

  Future<void> _startModel() async {
    // Respect the user's saved tier, but never load Standard on a 4 GB device.
    var tier = widget.storage.getModelTier();
    if (tier == ModelTier.standard) {
      final device = await DeviceInfo.detect();
      if (device.recommendedModelTier == 'lite') {
        tier = ModelTier.lite;
      }
    }
    await widget.manager.initialize(tier: tier);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.storage.getOnboardingDone()) {
      return const OnboardingScreen();
    }

    return StreamBuilder<ModelInfo>(
      stream: widget.manager.statusStream,
      initialData: widget.manager.info,
      builder: (context, snapshot) {
        final status = snapshot.data?.status ?? widget.manager.info.status;
        if (status == ModelStatus.notLoaded) {
          return const _StartupLoadingScreen();
        }
        if (status == ModelStatus.ready) {
          return const ChatScreen();
        }
        return const DownloadScreen();
      },
    );
  }
}

/// Shown only while the startup load is in flight.
class _StartupLoadingScreen extends StatelessWidget {
  const _StartupLoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Getting BeSmart ready…'),
          ],
        ),
      ),
    );
  }
}
