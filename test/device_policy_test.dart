import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/device_policy.dart';

void main() {
  test('thresholds live in ModelConfig', () {
    expect(ModelConfig.minRamMB, 4096);
    expect(ModelConfig.minFreeStorageMB, 5000);
  });

  test('RAM boundary is inclusive at 4096 MB', () {
    expect(
      DevicePolicy.meetsStandardRequirements(
        ramMB: 4095,
        freeStorageMB: 5000,
      ),
      isFalse,
    );
    expect(
      DevicePolicy.meetsStandardRequirements(
        ramMB: 4096,
        freeStorageMB: 5000,
      ),
      isTrue,
    );
  });

  test('storage boundary is inclusive at 5000 MB', () {
    expect(
      DevicePolicy.meetsStandardRequirements(
        ramMB: 4096,
        freeStorageMB: 4999,
      ),
      isFalse,
    );
    expect(
      DevicePolicy.meetsStandardRequirements(
        ramMB: 4096,
        freeStorageMB: 5000,
      ),
      isTrue,
    );
  });

  test('recommends Lite exactly when Standard requirements are unmet', () {
    expect(
      DevicePolicy.recommendedTier(ramMB: 4095, freeStorageMB: 9999),
      ModelTier.lite,
    );
    expect(
      DevicePolicy.recommendedTier(ramMB: 9999, freeStorageMB: 4999),
      ModelTier.lite,
    );
    expect(
      DevicePolicy.recommendedTier(ramMB: 4096, freeStorageMB: 5000),
      ModelTier.standard,
    );
    expect(
      DevicePolicy.recommendedTier(ramMB: 8192, freeStorageMB: 12000),
      ModelTier.standard,
    );
  });
}
