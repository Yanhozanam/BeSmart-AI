import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/services/model_manager.dart';
import 'package:be_smart_ai/services/model_service.dart';
import 'package:be_smart_ai/services/storage_service.dart';

import 'app_fakes.dart';

/// A scripted stand-in for [ModelProvider] so the settings screen's decision
/// logic (dialogs, persistence, navigation) can be driven deterministically.
///
/// The real [ModelProvider]/[svc.ModelService] behaviour is covered separately
/// in the model switch tests; this fake only pins what the screen does around a
/// scripted outcome.
class ScriptedModelProvider extends ModelProvider {
  ScriptedModelProvider({
    required super.service,
    super.storage,
    ModelTier tier = ModelTier.lite,
    ModelStatus status = ModelStatus.ready,
    ModelSwitchOutcome switchOutcome = ModelSwitchOutcome.switched,
    bool deleteOutcome = true,
    Object? deleteError,
  })  : _tier = tier,
        _status = status;

  final ModelTier _tier;
  final ModelStatus _status;
  ModelSwitchOutcome switchOutcome = ModelSwitchOutcome.switched;
  bool deleteOutcome = true;
  Object? deleteError;

  final List<ModelTier> upgradedTiers = <ModelTier>[];
  final List<ModelTier> downloadTargets = <ModelTier>[];
  int deleteCalls = 0;
  int downloadCalls = 0;

  @override
  ModelTier get currentTier => _tier;

  @override
  ModelInfo get currentModel => ModelInfo(status: _status, tier: _tier);

  @override
  bool get isReady => _status == ModelStatus.ready;

  @override
  Future<ModelSwitchOutcome> upgradeTier(ModelTier tier) async {
    upgradedTiers.add(tier);
    return switchOutcome;
  }

  @override
  void selectTierForDownload(ModelTier tier) {
    downloadTargets.add(tier);
  }

  @override
  Future<bool> deleteModel() async {
    deleteCalls++;
    final error = deleteError;
    if (error != null) {
      throw error;
    }
    return deleteOutcome;
  }

  @override
  Future<void> download() async {
    downloadCalls++;
  }
}

/// Builds a scripted provider backed by a model manager with a fake service.
ScriptedModelProvider scriptedProvider({StorageService? storage}) {
  return ScriptedModelProvider(
    storage: storage,
    service: ModelService(
      manager: ModelManager.forTesting(
        skipModelVerification: true,
        createService: (_, __, ___) => RecordingLLMService(
          tokens: const <String>['answer'],
        ),
      ),
    ),
  );
}
