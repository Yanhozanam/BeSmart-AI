import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:llamafu/src/llamafu_bindings.dart';

/// Deterministic in-process replacement for the native library.
///
/// The production streaming lifecycle is otherwise untestable on a host without
/// `libllamafu`. This double records native calls and lets each test decide
/// exactly when a read returns a token, no token, completion or an error.
final class FakeNativeApi implements LlamafuNativeApi {
  FakeNativeApi({this.tokens = const <String>[]});

  final List<String> tokens;
  int _tokenIndex = 0;

  int startCalls = 0;
  int cancelCalls = 0;
  int releaseCalls = 0;
  int completeCalls = 0;
  int freeStringCalls = 0;

  /// Every seed received by the FFI layer, in call order.
  final List<int> seeds = <int>[];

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
    seeds.add(params.ref.seed);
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
    seeds.add(params.ref.seed);
    if (startThrows) {
      throw StateError('native start failed');
    }
    final int effectiveError = startCalls <= busyStartFailures
        ? LLAMAFU_ERROR_STREAM_BUSY
        : startError;
    // A successful start clears any cancellation aimed at the predecessor,
    // matching the native start path. Each generation reads the token list
    // from the beginning, as a fresh native request would.
    if (effectiveError == 0) {
      canceled = false;
      _tokenIndex = 0;
      _yielded = false;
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
