import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';

typedef LlamafuError = Int32;

const int LLAMAFU_SUCCESS = 0;
const int LLAMAFU_ERROR_UNKNOWN = -1;
const int LLAMAFU_ERROR_INVALID_PARAM = -2;
const int LLAMAFU_ERROR_MODEL_LOAD_FAILED = -3;
const int LLAMAFU_ERROR_OUT_OF_MEMORY = -4;
const int LLAMAFU_ERROR_TOKENIZATION_FAILED = -10;
const int LLAMAFU_ERROR_DECODE_FAILED = -11;
const int LLAMAFU_ERROR_ABORTED = -36;
const int LLAMAFU_ERROR_RELEASE_INCOMPLETE = -37;
const int LLAMAFU_ERROR_RELEASE_IN_PROGRESS = -38;
const int LLAMAFU_ERROR_UNKNOWN_HANDLE = -39;
const int LLAMAFU_ERROR_JOIN_FAILED = -40;
const int LLAMAFU_ERROR_STREAM_NOT_DRAINED = -41;
const int LLAMAFU_ERROR_STREAM_QUEUE_FULL = -42;
const int LLAMAFU_ERROR_STREAM_BUSY = -43;
const int LLAMAFU_ERROR_COMPLETION_BUSY = -44;
const int LLAMAFU_ERROR_STREAM_STALLED = -45;

/// Maximum unread pieces the native producer may run ahead by.
///
/// Mirrors `LLAMAFU_STREAM_CREDIT_WINDOW` in `llamafu.h`. The native worker
/// waits for a credit before generating the next piece, so the consumer cannot
/// be outrun by more than this window regardless of how slowly it polls.
const int LLAMAFU_STREAM_CREDIT_WINDOW = 64;

// Native release states, mirroring LlamafuReleaseState in llamafu.h.
const int LLAMAFU_RELEASE_NONE = 0;
const int LLAMAFU_RELEASE_RETAINED = 1;
const int LLAMAFU_RELEASE_RELEASED = 2;
const int LLAMAFU_RELEASE_ALREADY_RELEASED = 3;
const int LLAMAFU_RELEASE_DESTROYING = 4;
const int LLAMAFU_RELEASE_UNKNOWN = 5;
const int LLAMAFU_RELEASE_BUSY = 6;

final class LlamafuModelParams extends Struct {
  external Pointer<Utf8> model_path;

  external Pointer<Utf8> mmproj_path;

  @Int32()
  external int n_threads;

  @Int32()
  external int n_ctx;

  @Uint8()
  external int use_gpu;
}

final class LlamafuInferParams extends Struct {
  external Pointer<Utf8> prompt;

  @Int32()
  external int max_tokens;

  @Float()
  external double temperature;

  @Int32()
  external int top_k;

  @Float()
  external double top_p;

  @Float()
  external double min_p;

  @Float()
  external double typical_p;

  @Float()
  external double repeat_penalty;

  @Int32()
  external int repeat_last_n;

  @Float()
  external double frequency_penalty;

  @Float()
  external double presence_penalty;

  @Uint8()
  external int penalize_nl;

  @Uint8()
  external int ignore_eos;

  @Int32()
  external int mirostat;

  @Float()
  external double mirostat_tau;

  @Float()
  external double mirostat_eta;

  @Uint32()
  external int seed;

  external Pointer<Utf8> grammar_str;

  external Pointer<Utf8> grammar_root;
}

/// Native release status returned by `llamafu_free_checked_ex`.
///
/// The layout must match `LlamafuReleaseStatus` in `llamafu.h`:
/// 12 bytes, 4-byte alignment, offsets 0, 4, 8, 9, 10 and 11.
final class LlamafuReleaseStatus extends Struct {
  @Int32()
  external int error;

  @Int32()
  external int state;

  @Bool()
  external bool joinAttempted;

  @Bool()
  external bool previousJoined;

  @Bool()
  external bool released;

  @Bool()
  external bool retained;
}

/// What a release attempt actually did with the native handle.
enum ReleaseDisposition {
  /// No handle was supplied; nothing was owned.
  none,

  /// The caller still owns the handle and may retry the release. Inference is
  /// not permitted after [close].
  retained,

  /// This call released the handle. The pointer must not be used again.
  released,

  /// An earlier call released the handle. This is an idempotent success.
  alreadyReleased,

  /// Teardown started but did not complete. The handle is neither usable nor
  /// safely retryable.
  consumed,

  /// Another release still owns the transition and did not settle in time.
  ///
  /// This is not [consumed]: the owner may still release the handle or restore
  /// it to live. A later retry is safe, but the handle must not be used for
  /// inference in the meantime.
  busy,

  /// The pointer was not recognised. It was not dereferenced and no ownership
  /// was claimed.
  unknown,
}

/// Maps the raw native state to a Dart disposition without guessing.
ReleaseDisposition releaseDispositionOf(LlamafuReleaseStatus status) {
  switch (status.state) {
    case LLAMAFU_RELEASE_NONE:
      return ReleaseDisposition.none;
    case LLAMAFU_RELEASE_RETAINED:
      return ReleaseDisposition.retained;
    case LLAMAFU_RELEASE_RELEASED:
      return ReleaseDisposition.released;
    case LLAMAFU_RELEASE_ALREADY_RELEASED:
      return ReleaseDisposition.alreadyReleased;
    case LLAMAFU_RELEASE_DESTROYING:
      return ReleaseDisposition.consumed;
    case LLAMAFU_RELEASE_BUSY:
      return ReleaseDisposition.busy;
    default:
      return ReleaseDisposition.unknown;
  }
}

extension ReleaseDispositionInfo on ReleaseDisposition {
  /// Whether the native side confirmed that the handle is fully released.
  bool get isConfirmedRelease =>
      this == ReleaseDisposition.released ||
      this == ReleaseDisposition.alreadyReleased ||
      this == ReleaseDisposition.none;

  /// Whether the caller may safely call release again.
  bool get canRetry =>
      this == ReleaseDisposition.retained || this == ReleaseDisposition.busy;
}

/// Native result of a stream start attempt.
///
/// The layout must match `LlamafuStreamStartStatus` in `llamafu.h`: 8 bytes,
/// 4-byte alignment, offsets 0, 4, 5, 6 and 7.
final class LlamafuStreamStartStatus extends Struct {
  @Int32()
  external int error;

  @Bool()
  external bool joinAttempted;

  @Bool()
  external bool previousJoined;

  @Bool()
  external bool started;

  @Bool()
  external bool preJoinError;
}

// Callback used by the old streaming API (kept for ABI compatibility)
typedef LlamafuStreamCallbackC = Void Function(Pointer<Utf8>, Pointer<Void>);

// Polling-based streaming read
typedef LlamafuReadStreamTokenC = LlamafuError Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>, Pointer<Bool>);

typedef LlamafuReadStreamTokenDart = int Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>, Pointer<Bool>);

// Init
typedef LlamafuInitC = LlamafuError Function(
    Pointer<LlamafuModelParams>, Pointer<Pointer<Void>>);

typedef LlamafuInitDart = int Function(
    Pointer<LlamafuModelParams>, Pointer<Pointer<Void>>);

// Complete (non-streaming)
typedef LlamafuCompleteC = LlamafuError Function(
    Pointer<Void>, Pointer<LlamafuInferParams>, Pointer<Pointer<Utf8>>);

typedef LlamafuCompleteDart = int Function(
    Pointer<Void>, Pointer<LlamafuInferParams>, Pointer<Pointer<Utf8>>);

// Complete streaming (start)
typedef LlamafuCompleteStreamC = LlamafuError Function(
    Pointer<Void>,
    Pointer<LlamafuInferParams>,
    Pointer<NativeFunction<LlamafuStreamCallbackC>>,
    Pointer<Void>);

typedef LlamafuCompleteStreamDart = int Function(
    Pointer<Void>,
    Pointer<LlamafuInferParams>,
    Pointer<NativeFunction<LlamafuStreamCallbackC>>,
    Pointer<Void>);

// Complete streaming with explicit join/start truth
typedef LlamafuCompleteStreamExC = LlamafuError Function(
    Pointer<Void>,
    Pointer<LlamafuInferParams>,
    Pointer<NativeFunction<LlamafuStreamCallbackC>>,
    Pointer<Void>,
    Pointer<LlamafuStreamStartStatus>);

typedef LlamafuCompleteStreamExDart = int Function(
    Pointer<Void>,
    Pointer<LlamafuInferParams>,
    Pointer<NativeFunction<LlamafuStreamCallbackC>>,
    Pointer<Void>,
    Pointer<LlamafuStreamStartStatus>);

// Free helpers
typedef LlamafuFreeStringC = Void Function(Pointer<Utf8>);
typedef LlamafuFreeStringDart = void Function(Pointer<Utf8>);

typedef LlamafuFreeC = Void Function(Pointer<Void>);
typedef LlamafuFreeDart = void Function(Pointer<Void>);

typedef LlamafuFreeCheckedExC = LlamafuError Function(
    Pointer<Void>, Pointer<LlamafuReleaseStatus>);
typedef LlamafuFreeCheckedExDart = int Function(
    Pointer<Void>, Pointer<LlamafuReleaseStatus>);

// Cancel stream
typedef LlamafuCancelStreamC = LlamafuError Function(Pointer<Void>);
typedef LlamafuCancelStreamDart = int Function(Pointer<Void>);

// Is streaming
typedef LlamafuIsStreamingC = Bool Function(Pointer<Void>);
typedef LlamafuIsStreamingDart = bool Function(Pointer<Void>);

// Native operations used by [Llamafu]. The production implementation is
// [LlamafuBindings]; tests may supply a deterministic in-process double so the
// Dart lifecycle can be exercised without a native library.
abstract interface class LlamafuNativeApi {
  int llamafuInit(
      Pointer<LlamafuModelParams> params, Pointer<Pointer<Void>> outPtr);

  int llamafuComplete(
      Pointer<Void> instance,
      Pointer<LlamafuInferParams> params,
      Pointer<Pointer<Utf8>> outResult);

  int llamafuCompleteStreamEx(
      Pointer<Void> instance,
      Pointer<LlamafuInferParams> params,
      Pointer<NativeFunction<LlamafuStreamCallbackC>> callback,
      Pointer<Void> userData,
      Pointer<LlamafuStreamStartStatus> outStatus);

  int llamafuReadStreamToken(Pointer<Void> instance,
      Pointer<Pointer<Utf8>> outToken, Pointer<Bool> outCompleted);

  void llamafuFreeString(Pointer<Utf8> str);

  int llamafuFreeCheckedEx(
      Pointer<Void> instance, Pointer<LlamafuReleaseStatus> outStatus);

  int llamafuCancelStream(Pointer<Void> instance);

  bool llamafuIsStreaming(Pointer<Void> instance);
}

final class LlamafuBindings implements LlamafuNativeApi {
  LlamafuBindings._();

  late final LlamafuInitDart _llamafuInit;
  late final LlamafuCompleteDart _llamafuComplete;
  late final LlamafuCompleteStreamDart _llamafuCompleteStream;
  late final LlamafuCompleteStreamExDart _llamafuCompleteStreamEx;
  late final LlamafuReadStreamTokenDart _llamafuReadStreamToken;
  late final LlamafuFreeStringDart _llamafuFreeString;
  late final LlamafuFreeDart _llamafuFree;
  late final LlamafuFreeCheckedExDart _llamafuFreeCheckedEx;
  late final LlamafuCancelStreamDart _llamafuCancelStream;
  late final LlamafuIsStreamingDart _llamafuIsStreaming;

  /// Resolves the native entry points required by this package.
  ///
  /// `llamafu_free_checked_ex`, `llamafu_complete_stream_ex` and
  /// `llamafu_read_stream_token` are mandatory. There is intentionally no
  /// fallback to the older `llamafu_free` symbol: the Dart package and
  /// `libllamafu` are built from the same source tree, and a library without the
  /// extended release contract cannot report truthfully whether a handle was
  /// released, retained or consumed.
  static Future<LlamafuBindings> init() async {
    DynamicLibrary lib;
    if (Platform.isAndroid) {
      lib = DynamicLibrary.open('libllamafu.so');
    } else if (Platform.isIOS) {
      lib = DynamicLibrary.process();
    } else if (Platform.isMacOS) {
      lib = DynamicLibrary.open('libllamafu.dylib');
    } else if (Platform.isWindows) {
      lib = DynamicLibrary.open('llamafu.dll');
    } else if (Platform.isLinux) {
      lib = DynamicLibrary.open('libllamafu.so');
    } else {
      throw UnsupportedError(
          'Unsupported platform: ${Platform.operatingSystem}');
    }

    final b = LlamafuBindings._();

    b._llamafuInit = lib
        .lookup<NativeFunction<LlamafuInitC>>('llamafu_init')
        .asFunction<LlamafuInitDart>();

    b._llamafuComplete = lib
        .lookup<NativeFunction<LlamafuCompleteC>>('llamafu_complete')
        .asFunction<LlamafuCompleteDart>();

    b._llamafuCompleteStream = lib
        .lookup<NativeFunction<LlamafuCompleteStreamC>>(
            'llamafu_complete_stream')
        .asFunction<LlamafuCompleteStreamDart>();

    b._llamafuCompleteStreamEx = lib
        .lookup<NativeFunction<LlamafuCompleteStreamExC>>(
            'llamafu_complete_stream_ex')
        .asFunction<LlamafuCompleteStreamExDart>();

    b._llamafuReadStreamToken = lib
        .lookup<NativeFunction<LlamafuReadStreamTokenC>>(
            'llamafu_read_stream_token')
        .asFunction<LlamafuReadStreamTokenDart>();

    b._llamafuFreeString = lib
        .lookup<NativeFunction<LlamafuFreeStringC>>('llamafu_free_string')
        .asFunction<LlamafuFreeStringDart>();

    b._llamafuFree = lib
        .lookup<NativeFunction<LlamafuFreeC>>('llamafu_free')
        .asFunction<LlamafuFreeDart>();

    b._llamafuFreeCheckedEx = lib
        .lookup<NativeFunction<LlamafuFreeCheckedExC>>(
            'llamafu_free_checked_ex')
        .asFunction<LlamafuFreeCheckedExDart>();

    b._llamafuCancelStream = lib
        .lookup<NativeFunction<LlamafuCancelStreamC>>('llamafu_cancel_stream')
        .asFunction<LlamafuCancelStreamDart>();

    b._llamafuIsStreaming = lib
        .lookup<NativeFunction<LlamafuIsStreamingC>>('llamafu_is_streaming')
        .asFunction<LlamafuIsStreamingDart>();

    return b;
  }

  /// Loads a model and publishes its handle through [outPtr].
  @override
  int llamafuInit(
          Pointer<LlamafuModelParams> params, Pointer<Pointer<Void>> outPtr) =>
      _llamafuInit(params, outPtr);

  /// Runs one blocking completion on [instance].
  @override
  int llamafuComplete(
          Pointer<Void> instance,
          Pointer<LlamafuInferParams> params,
          Pointer<Pointer<Utf8>> outResult) =>
      _llamafuComplete(instance, params, outResult);

  /// Starts a streaming generation, delivering pieces through [callback].
  int llamafuCompleteStream(
          Pointer<Void> instance,
          Pointer<LlamafuInferParams> params,
          Pointer<NativeFunction<LlamafuStreamCallbackC>> callback,
          Pointer<Void> userData) =>
      _llamafuCompleteStream(instance, params, callback, userData);

  /// Starts a stream and reports the previous-worker join truth in [outStatus].
  ///
  /// The status is written on every return path and distinguishes a join
  /// failure ([LLAMAFU_ERROR_JOIN_FAILED]) from an invalid request and from
  /// undrained tokens ([LLAMAFU_ERROR_STREAM_NOT_DRAINED]).
  @override
  int llamafuCompleteStreamEx(
          Pointer<Void> instance,
          Pointer<LlamafuInferParams> params,
          Pointer<NativeFunction<LlamafuStreamCallbackC>> callback,
          Pointer<Void> userData,
          Pointer<LlamafuStreamStartStatus> outStatus) =>
      _llamafuCompleteStreamEx(
          instance, params, callback, userData, outStatus);

  /// Reads one queued piece from the native stream.
  @override
  int llamafuReadStreamToken(Pointer<Void> instance,
          Pointer<Pointer<Utf8>> outToken, Pointer<Bool> outCompleted) =>
      _llamafuReadStreamToken(instance, outToken, outCompleted);

  /// Frees a string returned by the native library.
  @override
  void llamafuFreeString(Pointer<Utf8> str) => _llamafuFreeString(str);

  /// Legacy void release. Prefer [llamafuFreeCheckedEx].
  void llamafuFree(Pointer<Void> instance) => _llamafuFree(instance);

  /// Releases [instance] and writes the full release status into [outStatus].
  ///
  /// Prefer this over [llamafuFree]: only the extended API can prove whether
  /// the handle was retained, released, busy or consumed by a failed teardown.
  @override
  int llamafuFreeCheckedEx(
          Pointer<Void> instance, Pointer<LlamafuReleaseStatus> outStatus) =>
      _llamafuFreeCheckedEx(instance, outStatus);

  /// Requests cancellation of the active stream on [instance].
  @override
  int llamafuCancelStream(Pointer<Void> instance) =>
      _llamafuCancelStream(instance);

  /// Whether [instance] currently has an active streaming generation.
  @override
  bool llamafuIsStreaming(Pointer<Void> instance) =>
      _llamafuIsStreaming(instance);
}
