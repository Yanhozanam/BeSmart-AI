import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:llamafu/src/llamafu_base.dart';
import 'package:llamafu/src/llamafu_bindings.dart';
import 'package:test/test.dart';

/// Deterministic in-process replacement for the native library.
///
/// The production streaming lifecycle is otherwise untestable on a host without
/// `libllamafu`. This double records native calls and lets each test decide
/// exactly when a read returns a token, no token, completion or an error.
final class _FakeNativeApi implements LlamafuNativeApi {
  _FakeNativeApi({this.tokens = const <String>[]});

  final List<String> tokens;
  int _tokenIndex = 0;

  int startCalls = 0;
  int cancelCalls = 0;
  int releaseCalls = 0;
  int completeCalls = 0;
  int freeStringCalls = 0;

  int startError = 0;
  bool startThrows = false;
  bool canceled = false;

  /// Number of leading start attempts that answer `LLAMAFU_ERROR_STREAM_BUSY`
  /// before [startError] applies. Deterministic replacement for a stream that
  /// is still winding down.
  int busyStartFailures = 0;

  bool completeThrows = false;
  String? completeResult = 'ok';

  int releaseState = LLAMAFU_RELEASE_RELEASED;
  int releaseError = LLAMAFU_SUCCESS;
  bool releaseThrows = false;

  /// Forces one empty poll after this many tokens so the polling loop yields.
  /// Used to deliver a cancellation while a generation is running.
  int yieldAfterTokens = -1;
  bool _yielded = false;

  @override
  int llamafuInit(
      Pointer<LlamafuModelParams> params, Pointer<Pointer<Void>> outPtr) {
    outPtr.value = Pointer<Void>.fromAddress(2);
    return 0;
  }

  @override
  int llamafuComplete(
    Pointer<Void> instance,
    Pointer<LlamafuInferParams> params,
    Pointer<Pointer<Utf8>> outResult,
  ) {
    completeCalls++;
    if (completeThrows) {
      throw StateError('native complete failed');
    }
    final String? text = completeResult;
    outResult.value = text == null ? nullptr : text.toNativeUtf8();
    return 0;
  }

  @override
  int llamafuCompleteStreamEx(
    Pointer<Void> instance,
    Pointer<LlamafuInferParams> params,
    Pointer<NativeFunction<LlamafuStreamCallbackC>> callback,
    Pointer<Void> userData,
    Pointer<LlamafuStreamStartStatus> outStatus,
  ) {
    startCalls++;
    if (startThrows) {
      throw StateError('native start failed');
    }
    final int effectiveError =
        startCalls <= busyStartFailures ? LLAMAFU_ERROR_STREAM_BUSY : startError;
    // A successful start clears any cancellation aimed at the predecessor,
    // matching the native start path.
    if (effectiveError == 0) {
      canceled = false;
    }
    outStatus.ref
      ..error = effectiveError
      ..joinAttempted = false
      ..previousJoined = false
      ..started = effectiveError == 0
      ..preJoinError = effectiveError != 0;
    return effectiveError;
  }

  @override
  int llamafuReadStreamToken(
    Pointer<Void> instance,
    Pointer<Pointer<Utf8>> outToken,
    Pointer<Bool> outCompleted,
  ) {
    if (canceled) {
      outCompleted.value = true;
      return LLAMAFU_ERROR_ABORTED;
    }
    if (yieldAfterTokens >= 0 &&
        !_yielded &&
        _tokenIndex >= yieldAfterTokens) {
      _yielded = true;
      return LLAMAFU_ERROR_UNKNOWN;
    }
    if (_tokenIndex < tokens.length) {
      outToken.value = tokens[_tokenIndex++].toNativeUtf8();
      return LLAMAFU_SUCCESS;
    }
    outCompleted.value = true;
    return LLAMAFU_SUCCESS;
  }

  @override
  void llamafuFreeString(Pointer<Utf8> str) {
    freeStringCalls++;
    malloc.free(str);
  }

  @override
  int llamafuFreeCheckedEx(
    Pointer<Void> instance,
    Pointer<LlamafuReleaseStatus> outStatus,
  ) {
    releaseCalls++;
    if (releaseThrows) {
      throw StateError('native release failed');
    }
    outStatus.ref
      ..error = releaseError
      ..state = releaseState
      ..joinAttempted = false
      ..previousJoined = false
      ..released =
          releaseState == LLAMAFU_RELEASE_RELEASED ||
              releaseState == LLAMAFU_RELEASE_ALREADY_RELEASED
      ..retained = releaseState == LLAMAFU_RELEASE_RETAINED;
    return releaseError;
  }

  @override
  int llamafuCancelStream(Pointer<Void> instance) {
    cancelCalls++;
    canceled = true;
    return LLAMAFU_SUCCESS;
  }

  @override
  bool llamafuIsStreaming(Pointer<Void> instance) => false;
}

void main() {
  group('completeStream starts only for a subscriber', () {
    test('an unlistened stream makes no native start call', () async {
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a']);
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
      final _FakeNativeApi api =
          _FakeNativeApi(tokens: <String>['a', 'b', 'c']);
      final Llamafu model = Llamafu.forTesting(api);

      final List<String> received =
          await model.completeStream(prompt: 'hello').toList();

      expect(received, <String>['a', 'b', 'c']);
      expect(api.startCalls, 1);
      model.close();
    });

    test('cancelling immediately after listen prevents the native start',
        () async {
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      final StreamSubscription<String> subscription =
          model.completeStream(prompt: 'hello').listen((_) {});
      await subscription.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(api.startCalls, 0);
      model.close();
    });

    test('close before subscription does not start generation', () async {
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a']);
      final Llamafu model = Llamafu.forTesting(api);

      final Stream<String> stream = model.completeStream(prompt: 'hello');
      model.close();
      expect(api.releaseCalls, 1);

      expect(await stream.toList(), isEmpty);
      expect(api.startCalls, 0);
    });

    test('cancellation during generation stops polling and closes once',
        () async {
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a', 'b'])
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
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a'])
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
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a'])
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
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a'])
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
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a']);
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
      final _FakeNativeApi api = _FakeNativeApi(tokens: <String>['a']);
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
      final _FakeNativeApi api = _FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api);

      expect(await model.complete(prompt: 'hello'), 'ok');
      expect(api.completeCalls, 1);
      expect(api.freeStringCalls, 1);
      model.close();
    });

    test('an FFI exception does not poison the next completion', () async {
      final _FakeNativeApi api = _FakeNativeApi()..completeThrows = true;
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
      final _FakeNativeApi api = _FakeNativeApi()..completeResult = null;
      final Llamafu model = Llamafu.forTesting(api);

      await expectLater(
        model.complete(prompt: 'hello'),
        throwsA(isA<Exception>()),
      );
      expect(api.freeStringCalls, 0);
      model.close();
    });

    test('complete after close is rejected without a native call', () async {
      final _FakeNativeApi api = _FakeNativeApi();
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
      final _FakeNativeApi api = _FakeNativeApi()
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
      final _FakeNativeApi api = _FakeNativeApi()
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
      final _FakeNativeApi api = _FakeNativeApi()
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
      final _FakeNativeApi api = _FakeNativeApi()..releaseThrows = true;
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
      final _FakeNativeApi api = _FakeNativeApi();
      final Llamafu model = Llamafu.forTesting(api);

      model.close();
      model.close();
      expect(api.releaseCalls, 1);
      expect(model.hasPendingRelease, isFalse);
    });
  });
}
