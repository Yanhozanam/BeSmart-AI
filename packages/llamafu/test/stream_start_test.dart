import 'dart:async';

import 'package:llamafu/src/llamafu_base.dart';
import 'package:llamafu/src/llamafu_bindings.dart';
import 'package:test/test.dart';

import 'support/fake_native_api.dart';

void main() {
  group('completeStream starts only for a subscriber', () {
    test('an unlistened stream makes no native start call', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      model.completeStream(prompt: 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(api.startCalls, 0);
      expect(api.releaseCalls, 0);
      model.close();
      expect(api.releaseCalls, 1);
    });

    test('a listener starts generation and receives every token once',
        () async {
      final FakeNativeApi api =
          FakeNativeApi(tokens: <String>['a', 'b', 'c']);
      final Llamafu model = Llamafu.forTesting(api);

      final List<String> received =
          await model.completeStream(prompt: 'hello').toList();

      expect(received, <String>['a', 'b', 'c']);
      expect(api.startCalls, 1);
      model.close();
    });

    test('cancelling immediately after listen prevents the native start',
        () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      final StreamSubscription<String> subscription =
          model.completeStream(prompt: 'hello').listen((_) {});
      await subscription.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(api.startCalls, 0);
      model.close();
    });

    test('close before subscription does not start generation', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      final Stream<String> stream = model.completeStream(prompt: 'hello');
      model.close();
      expect(api.releaseCalls, 1);

      expect(await stream.toList(), isEmpty);
      expect(api.startCalls, 0);
    });

    test('cancellation during generation stops polling and closes once',
        () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a', 'b'])
        ..yieldAfterTokens = 1;
      final Llamafu model = Llamafu.forTesting(api);

      final List<String> received = <String>[];
      Object? streamError;
      final Completer<void> done = Completer<void>();

      model.completeStream(prompt: 'hello').listen((String token) {
        received.add(token);
        // Stop as soon as the consumer has seen output. The fake backend
        // observes this on the next poll and publishes completion.
        model.cancelStream();
      }, onError: (Object error) {
        streamError = error;
      }, onDone: done.complete);

      await done.future.timeout(const Duration(seconds: 5));

      expect(received, <String>['a']);
      expect(streamError, isNull);
      expect(api.cancelCalls, greaterThanOrEqualTo(1));
      expect(api.startCalls, 1);
      model.close();
    });

    test('startup failure surfaces one error and no tokens', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a'])
        ..startError = LLAMAFU_ERROR_JOIN_FAILED;
      final Llamafu model = Llamafu.forTesting(api);

      final List<Object> errors = <Object>[];
      final List<String> received = <String>[];
      await model
          .completeStream(prompt: 'hello')
          .handleError((Object error) => errors.add(error))
          .forEach(received.add);

      expect(errors, hasLength(1));
      expect(received, isEmpty);
      expect(api.startCalls, 1);
      model.close();
    });

    test('a stream-busy start retries after cancelling the predecessor',
        () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a'])
        ..busyStartFailures = 1;
      final Llamafu model = Llamafu.forTesting(api);

      final List<String> received =
          await model.completeStream(prompt: 'hello').toList();

      expect(received, <String>['a']);
      expect(api.startCalls, 2);
      expect(api.cancelCalls, greaterThanOrEqualTo(1));
      model.close();
    });

    test('a completion-busy start is not retried or cancelled', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a'])
        ..startError = LLAMAFU_ERROR_COMPLETION_BUSY;
      final Llamafu model = Llamafu.forTesting(api);

      final List<Object> errors = <Object>[];
      await model
          .completeStream(prompt: 'hello')
          .handleError((Object error) => errors.add(error))
          .forEach((_) {});

      expect(errors, hasLength(1));
      // A blocking completion owns the context. Starting a stream must not
      // retry against it; only a stream owner is a winding-down predecessor.
      // (The error path may still request cancellation of its own failed
      // generation, which is harmless when nothing started.)
      expect(api.startCalls, 1);
      model.close();
    });

    test('a second listen attempt is rejected by the stream contract',
        () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      final Stream<String> stream = model.completeStream(prompt: 'hello');
      final StreamSubscription<String> first =
          stream.listen((_) {}, onError: (Object _) {});
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(() => stream.listen((_) {}), throwsStateError);
      await first.cancel();
      model.close();
    });

    test('an unlistened stream does not block a later generation', () async {
      final FakeNativeApi api = FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      model.completeStream(prompt: 'never listened');
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final List<String> received =
          await model.completeStream(prompt: 'listened').toList();

      expect(received, <String>['a']);
      expect(api.startCalls, 1);
      model.close();
    });
  });

  group('complete allocation cleanup', () {
    test('returns text and frees exactly one native result', () async {
      final FakeNativeApi api = FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api);

      expect(await model.complete(prompt: 'hello'), 'ok');
      expect(api.completeCalls, 1);
      expect(api.freeStringCalls, 1);
      model.close();
    });

    test('an FFI exception does not poison the next completion', () async {
      final FakeNativeApi api = FakeNativeApi()..completeThrows = true;
      final Llamafu model = Llamafu.forTesting(api);

      await expectLater(
        model.complete(prompt: 'hello'),
        throwsA(isA<StateError>()),
      );
      expect(api.freeStringCalls, 0);

      api.completeThrows = false;
      expect(await model.complete(prompt: 'again'), 'ok');
      expect(api.completeCalls, 2);
      expect(api.freeStringCalls, 1);
      model.close();
    });

    test('a null result without an error is rejected', () async {
      final FakeNativeApi api = FakeNativeApi()..completeResult = null;
      final Llamafu model = Llamafu.forTesting(api);

      await expectLater(
        model.complete(prompt: 'hello'),
        throwsA(isA<Exception>()),
      );
      expect(api.freeStringCalls, 0);
      model.close();
    });

    test('complete after close is rejected without a native call', () async {
      final FakeNativeApi api = FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api)..close();

      await expectLater(
        model.complete(prompt: 'hello'),
        throwsA(isA<StateError>()),
      );
      expect(api.completeCalls, 0);
    });
  });

  group('release recovery', () {
    test('a busy release keeps ownership and succeeds on retry', () {
      final FakeNativeApi api = FakeNativeApi()
        ..releaseState = LLAMAFU_RELEASE_BUSY
        ..releaseError = LLAMAFU_ERROR_RELEASE_IN_PROGRESS;
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      expect(api.releaseCalls, 1);
      expect(model.isClosed, isTrue);
      expect(model.hasPendingRelease, isTrue);
      expect(model.releaseError, LLAMAFU_ERROR_RELEASE_IN_PROGRESS);

      // The first owner settles: the handle is now confirmed released.
      api
        ..releaseState = LLAMAFU_RELEASE_RELEASED
        ..releaseError = LLAMAFU_SUCCESS;
      expect(model.retryRelease(), isTrue);
      expect(api.releaseCalls, 2);
      expect(model.hasPendingRelease, isFalse);
      expect(model.releaseError, isNull);
    });

    test('a retained release stays owned and is retried once', () {
      final FakeNativeApi api = FakeNativeApi()
        ..releaseState = LLAMAFU_RELEASE_RETAINED
        ..releaseError = LLAMAFU_ERROR_UNKNOWN;
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      expect(model.hasPendingRelease, isTrue);
      expect(model.releaseError, LLAMAFU_ERROR_UNKNOWN);

      api
        ..releaseState = LLAMAFU_RELEASE_RELEASED
        ..releaseError = LLAMAFU_SUCCESS;
      expect(model.retryRelease(), isTrue);
      expect(api.releaseCalls, 2);
      expect(model.hasPendingRelease, isFalse);
    });

    test('a consumed release is never retried', () {
      final FakeNativeApi api = FakeNativeApi()
        ..releaseState = LLAMAFU_RELEASE_DESTROYING
        ..releaseError = LLAMAFU_ERROR_RELEASE_INCOMPLETE;
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      expect(api.releaseCalls, 1);
      expect(model.releaseError, LLAMAFU_ERROR_RELEASE_INCOMPLETE);

      // The pointer must not be passed to the native library again.
      expect(model.retryRelease(), isFalse);
      expect(api.releaseCalls, 1);
      expect(model.hasPendingRelease, isTrue);
    });

    test('an exception during release keeps ownership and never retries', () {
      final FakeNativeApi api = FakeNativeApi()..releaseThrows = true;
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      expect(api.releaseCalls, 1);
      expect(model.hasPendingRelease, isTrue);
      expect(model.releaseError, isNotNull);

      // The disposition is unknown, so a retry is unsafe.
      expect(model.retryRelease(), isFalse);
      expect(api.releaseCalls, 1);
    });

    test('closing twice does not release twice', () {
      final FakeNativeApi api = FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      model.close();
      expect(api.releaseCalls, 1);
      expect(model.hasPendingRelease, isFalse);
    });
  });
}
