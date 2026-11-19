import 'package:llamafu/src/llamafu_base.dart';
import 'package:test/test.dart';

import 'support/fake_native_api.dart';

/// A seed must be drawn per native request so repeating the same prompt does
/// not sample the identical token sequence. These tests only prove that a
/// different value reaches the FFI layer; they cannot prove that output varies
/// on a device.
void main() {
  group('per-request seed', () {
    test('two consecutive completions pass different drawn seeds', () async {
      final FakeNativeApi api = FakeNativeApi();
      final List<int> draws = <int>[111, 222];
      int calls = 0;
      final Llamafu model =
          Llamafu.forTesting(api, seedGenerator: () => draws[calls++]);

      expect(await model.complete(prompt: 'hello'), 'ok');
      expect(await model.complete(prompt: 'hello'), 'ok');

      expect(
        calls,
        2,
        reason: 'one draw per request, not per byte or per retry',
      );
      expect(api.seeds, <int>[111, 222]);
      model.close();
    });

    test('an explicit seed is forwarded unchanged and nothing is drawn',
        () async {
      final FakeNativeApi api = FakeNativeApi();
      int calls = 0;
      final Llamafu model = Llamafu.forTesting(api, seedGenerator: () {
        calls++;
        return 7;
      });

      await model.complete(prompt: 'hello', seed: 123456);

      expect(api.seeds, <int>[123456]);
      expect(calls, 0, reason: 'an explicit seed must be deterministic');
      model.close();
    });

    test('drawn seeds stay inside the uint32 range', () async {
      final FakeNativeApi api = FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api); // clock-seeded default

      for (int i = 0; i < 200; i++) {
        await model.complete(prompt: 'hello');
      }

      expect(api.seeds, hasLength(200));
      expect(
        api.seeds.every((int seed) => seed >= 0 && seed <= 0xFFFFFFFF),
        isTrue,
        reason: 'every seed crosses the FFI boundary as uint32_t',
      );
      expect(api.seeds.toSet().length, greaterThan(1),
          reason: 'a constant default would defeat per-request sampling');
      model.close();
    });

    test('an explicit seed outside uint32 is rejected before the FFI call',
        () async {
      final FakeNativeApi api = FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api);

      await expectLater(
        model.complete(prompt: 'hello', seed: -1),
        throwsArgumentError,
      );
      await expectLater(
        model.complete(prompt: 'hello', seed: 0x100000000),
        throwsArgumentError,
      );
      expect(api.completeCalls, 0);
      model.close();
    });

    test('streaming draws a fresh seed per start', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final List<int> draws = <int>[333, 444];
      int calls = 0;
      final Llamafu model =
          Llamafu.forTesting(api, seedGenerator: () => draws[calls++]);

      expect(await model.completeStream(prompt: 'hello').toList(),
          <String>['a']);
      expect(await model.completeStream(prompt: 'hello').toList(),
          <String>['a']);

      expect(calls, 2);
      expect(api.seeds, <int>[333, 444]);
      model.close();
    });

    test('streaming forwards an explicit seed and a busy retry reuses it',
        () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a'])
        ..busyStartFailures = 1;
      int calls = 0;
      final Llamafu model = Llamafu.forTesting(api, seedGenerator: () {
        calls++;
        return 9;
      });

      // The first start is refused as busy and retried; both attempts belong
      // to the same request and must carry the same seed.
      expect(await model.completeStream(prompt: 'hello', seed: 98765).toList(),
          <String>['a']);

      expect(calls, 0);
      expect(api.seeds, <int>[98765, 98765]);
      model.close();
    });
  });
}
