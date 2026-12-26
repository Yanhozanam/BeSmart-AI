import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'package:ffi/ffi.dart';
import 'llamafu_bindings.dart' as bindings;
import 'utf8_assembler.dart';

/// Draws the seed for one inference request.
///
/// Injectable so tests can make seed selection deterministic. Production uses
/// a clock-seeded [Random]; [Random.secure] is deliberately not used.
typedef SeedGenerator = int Function();

class Llamafu {
  late final bindings.LlamafuNativeApi _bind;
  Pointer<Void>? _instance;

  /// Source of per-request seeds. Never consulted when the caller passes one.
  final SeedGenerator _seedGenerator;

  /// Clock-seeded by construction. Not [Random.secure]: a seed only needs to
  /// differ between requests, not resist prediction.
  static final Random _seedRandom = Random();

  /// A uint32 seed in 1..2^32-1.
  ///
  /// Zero is skipped because the native layer treats 0 as "unset" and
  /// substitutes its own constant (42), which would make requests repeat.
  static int _defaultSeedGenerator() => 1 + _seedRandom.nextInt(0xFFFFFFFF);

  bool _closed = false;

  /// Error code from the most recent release attempt, or null when the last
  /// attempt (if any) confirmed release.
  int? _releaseError;

  /// What the most recent release attempt did with the native handle.
  ///
  /// Only [bindings.ReleaseDisposition.retained] may be retried; a consumed or
  /// unknown pointer must never be passed to the native release API again.
  bindings.ReleaseDisposition? _releaseDisposition;

  int _pollingSessions = 0;
  int _generationEpoch = 0;
  Future<void> _startQueue = Future<void>.value();

  /// Pause gate for the generation whose polling loop is currently running.
  ///
  /// Generations are serialized, so a single reference is enough. It lets
  /// [cancelStream] and [close] wake a paused loop so cancellation is observed
  /// instead of waiting forever for a resume.
  _StreamPauseGate? _activePauseGate;

  Llamafu._(this._bind, Pointer<Void> instance)
      : _instance = instance,
        _seedGenerator = _defaultSeedGenerator;

  /// Creates a handle around [api] for lifecycle tests.
  ///
  /// [instance] is an opaque non-null token; a test double must never
  /// dereference it. Production code must use [init]. [seedGenerator] makes
  /// seed selection deterministic in tests.
  Llamafu.forTesting(
    bindings.LlamafuNativeApi api, {
    Pointer<Void>? instance,
    SeedGenerator? seedGenerator,
  })  : _bind = api,
        _instance = instance ?? Pointer<Void>.fromAddress(1),
        _seedGenerator = seedGenerator ?? _defaultSeedGenerator;

  static const int maxPromptLength = 100000;
  static const int maxTokens = 8192;
  static const double minTemperature = 0.0;
  static const double maxTemperature = 2.0;

  static bool _isValidFilePath(String filePath) => true;

  static bool _isValidParameter(double value, double min, double max) =>
      value >= min && value <= max && value.isFinite;

  /// Accepts only values that fit the native `uint32_t seed` field.
  static void _validateSeed(int? seed) {
    if (seed == null) {
      return;
    }
    if (seed < 0 || seed > 0xFFFFFFFF) {
      throw ArgumentError('Invalid seed: $seed (must be a uint32)');
    }
  }

  /// The seed for one request: the caller's value, or a fresh draw.
  int _resolveSeed(int? seed) => seed ?? _seedGenerator();

  static bool _isValidPrompt(String prompt) {
    if (prompt.contains('\0')) return false;
    if (prompt.length > maxPromptLength) return false;
    for (int i = 0; i < prompt.length; i++) {
      final codeUnit = prompt.codeUnitAt(i);
      if (codeUnit < 32 && codeUnit != 9 && codeUnit != 10 && codeUnit != 13) {
        return false;
      }
    }
    return true;
  }

  Pointer<Void> get _handle {
    final instance = _instance;
    if (_closed || instance == null) {
      throw StateError('Llamafu is closed');
    }
    return instance;
  }

  /// Whether [close] has been called.
  bool get isClosed => _closed;

  /// Error code from the most recent native release attempt.
  ///
  /// Non-null means the handle was not confirmed released. When
  /// [hasPendingRelease] is true, inspect this value before calling
  /// [retryRelease].
  int? get releaseError => _releaseError;

  /// Whether a native release is still owned or unresolved after [close].
  ///
  /// This is true while an active polling loop finishes, when the native
  /// release was retained, and when an incomplete teardown left [releaseError]
  /// set. The handle is never used for inference once [isClosed] is true.
  bool get hasPendingRelease =>
      _closed && (_instance != null || _releaseError != null);

  static Future<Llamafu> init({
    required String modelPath,
    int threads = 4,
    int contextSize = 512,
  }) async {
    if (!_isValidFilePath(modelPath)) {
      throw ArgumentError('Invalid model path: $modelPath');
    }
    if (threads < 1 || threads > 64) {
      throw ArgumentError('Invalid thread count: $threads (must be 1-64)');
    }
    if (contextSize < 1 || contextSize > 32768) {
      throw ArgumentError(
          'Invalid context size: $contextSize (must be 1-32768)');
    }

    final modelFile = File(modelPath);
    if (!await modelFile.exists()) {
      throw ArgumentError('Model file does not exist: $modelPath');
    }

    final b = await bindings.LlamafuBindings.init();

    final modelParams = malloc<bindings.LlamafuModelParams>();
    final modelPathPtr = modelPath.toNativeUtf8();
    final outPtr = malloc<Pointer<Void>>();
    try {
      modelParams.ref.model_path = modelPathPtr;
      modelParams.ref.mmproj_path = nullptr;
      modelParams.ref.n_threads = threads;
      modelParams.ref.n_ctx = contextSize;
      modelParams.ref.use_gpu = 0;

      final result = b.llamafuInit(modelParams, outPtr);
      if (result != 0) {
        throw Exception('Failed to initialize Llamafu (error $result)');
      }
      if (outPtr.value == nullptr) {
        throw Exception('Llamafu initialization returned a null instance');
      }
      return Llamafu._(b, outPtr.value);
    } finally {
      malloc.free(modelPathPtr);
      malloc.free(modelParams);
      malloc.free(outPtr);
    }
  }

  Future<String> complete({
    required String prompt,
    int maxTokens = 128,
    double temperature = 0.8,
    int? seed,
  }) async {
    if (!_isValidPrompt(prompt)) {
      throw ArgumentError('Invalid prompt');
    }
    if (maxTokens < 1 || maxTokens > Llamafu.maxTokens) {
      throw ArgumentError('Invalid maxTokens: $maxTokens');
    }
    if (!_isValidParameter(temperature, minTemperature, maxTemperature)) {
      throw ArgumentError('Invalid temperature: $temperature');
    }
    _validateSeed(seed);

    final instance = _handle;
    final params = malloc<bindings.LlamafuInferParams>();
    Pointer<Utf8>? promptPtr;
    Pointer<Pointer<Utf8>>? outResult;
    Pointer<Utf8>? resultPtr;
    try {
      promptPtr = prompt.toNativeUtf8();
      params.ref.prompt = promptPtr;
      params.ref.max_tokens = maxTokens;
      params.ref.temperature = temperature;
      params.ref.top_k = 40;
      params.ref.top_p = 0.95;
      params.ref.min_p = 0.0;
      params.ref.typical_p = 1.0;
      params.ref.repeat_penalty = 1.1;
      params.ref.repeat_last_n = 64;
      params.ref.frequency_penalty = 0.0;
      params.ref.presence_penalty = 0.0;
      params.ref.penalize_nl = 1;
      params.ref.ignore_eos = 0;
      params.ref.mirostat = 0;
      params.ref.mirostat_tau = 5.0;
      params.ref.mirostat_eta = 0.1;
      params.ref.seed = _resolveSeed(seed);
      params.ref.grammar_str = nullptr;
      params.ref.grammar_root = nullptr;

      outResult = malloc<Pointer<Utf8>>();
      outResult.value = nullptr;
      final result = _bind.llamafuComplete(instance, params, outResult);
      if (result != 0) {
        throw Exception('Completion failed (error $result)');
      }
      resultPtr = outResult.value;
      if (resultPtr == nullptr) {
        throw Exception('Completion returned a null result');
      }
      return resultPtr.toDartString();
    } finally {
      // Every allocation is released exactly once, including when the FFI call
      // or the Dart conversion throws.
      // A zero-address Pointer is not a Dart null: check the address explicitly.
      if (resultPtr != null && resultPtr.address != 0) {
        _bind.llamafuFreeString(resultPtr);
      }
      if (outResult != null) {
        malloc.free(outResult);
      }
      if (promptPtr != null) {
        malloc.free(promptPtr);
      }
      malloc.free(params);
    }
  }

  /// Starts a streaming completion.
  ///
  /// Generations are serialized. The returned stream is pause-aware: while its
  /// subscription is paused the polling loop stops reading tokens. The native
  /// producer is credit-limited to
  /// [bindings.LLAMAFU_STREAM_CREDIT_WINDOW] unread pieces, so a paused or slow
  /// consumer applies real backpressure instead of growing a queue. A producer
  /// that is blocked on a full window is woken by cancellation and by close;
  /// if the consumer neither reads nor cancels it stops after the native stall
  /// timeout with `LLAMAFU_ERROR_STREAM_STALLED`.
  Stream<String> completeStream({
    required String prompt,
    int maxTokens = 128,
    double temperature = 0.8,
    int? seed,
  }) {
    if (!_isValidPrompt(prompt)) {
      throw ArgumentError('Invalid prompt');
    }
    if (maxTokens < 1 || maxTokens > Llamafu.maxTokens) {
      throw ArgumentError('Invalid maxTokens: $maxTokens');
    }
    if (!_isValidParameter(temperature, minTemperature, maxTemperature)) {
      throw ArgumentError('Invalid temperature: $temperature');
    }
    _validateSeed(seed);
    if (_closed) {
      throw StateError('Llamafu is closed');
    }

    final epoch = ++_generationEpoch;
    final pauseGate = _StreamPauseGate();
    late final StreamController<String> controller;
    controller = StreamController<String>(
      // Native generation must not start before a consumer exists. Starting at
      // stream creation lets an unlistened stream accumulate work and occupy
      // the serialized generation queue even though nobody can receive tokens.
      onListen: () {
        _enqueueStreamStart(
          epoch,
          prompt,
          maxTokens,
          temperature,
          seed,
          controller,
          pauseGate,
        );
      },
      onPause: pauseGate.pause,
      onResume: pauseGate.resume,
    );
    controller.onCancel = () {
      // A paused loop is waiting on the gate, not on the native reader. Wake it
      // so the cancellation request is polled and the worker can terminate.
      pauseGate.resume();
      if (epoch == _generationEpoch) {
        cancelStream();
      }
    };

    return controller.stream;
  }

  /// Enqueues the native start after the first listener has subscribed.
  ///
  /// The epoch check covers cancellation that happened between [completeStream]
  /// and the subscription (or in the same turn as the subscription): no native
  /// call is made for a generation that is already stale.
  void _enqueueStreamStart(
    int epoch,
    String prompt,
    int maxTokens,
    double temperature,
    int? seed,
    StreamController<String> controller,
    _StreamPauseGate pauseGate,
  ) {
    if (_closed || epoch != _generationEpoch) {
      pauseGate.dispose();
      unawaited(controller.close());
      return;
    }

    // Serialize generations. A new native stream may only start after the
    // previous polling loop has fully exited, even when the caller cancels and
    // immediately sends again.
    final previous = _startQueue;
    final next = previous.then((_) {
      return _runStreamWhenReady(
        epoch,
        prompt,
        maxTokens,
        temperature,
        seed,
        controller,
        pauseGate,
      );
    });
    _startQueue = next.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
  }

  Future<void> _runStreamWhenReady(
    int epoch,
    String prompt,
    int maxTokens,
    double temperature,
    int? seed,
    StreamController<String> controller,
    _StreamPauseGate pauseGate,
  ) async {
    if (_closed || epoch != _generationEpoch) {
      pauseGate.dispose();
      await controller.close();
      return;
    }
    await _runStream(
      prompt,
      maxTokens,
      temperature,
      seed,
      controller,
      pauseGate,
    );
  }

  Future<void> _runStream(
    String prompt,
    int maxTokens,
    double temperature,
    int? seed,
    StreamController<String> controller,
    _StreamPauseGate pauseGate,
  ) async {
    _pollingSessions++;
    _activePauseGate = pauseGate;
    Pointer<bindings.LlamafuInferParams>? paramsPtr;
    Pointer<Utf8>? promptPtr;
    Pointer<Pointer<Utf8>>? outToken;
    Pointer<Bool>? outCompleted;
    Pointer<bindings.LlamafuStreamStartStatus>? outStatus;

    try {
      final instance = _handle;
      final params = malloc<bindings.LlamafuInferParams>();
      paramsPtr = params;
      promptPtr = prompt.toNativeUtf8();
      params.ref.prompt = promptPtr;
      params.ref.max_tokens = maxTokens;
      params.ref.temperature = temperature;
      params.ref.top_k = 40;
      params.ref.top_p = 0.95;
      params.ref.min_p = 0.0;
      params.ref.typical_p = 1.0;
      params.ref.repeat_penalty = 1.1;
      params.ref.repeat_last_n = 64;
      params.ref.frequency_penalty = 0.0;
      params.ref.presence_penalty = 0.0;
      params.ref.penalize_nl = 1;
      params.ref.ignore_eos = 0;
      params.ref.mirostat = 0;
      params.ref.mirostat_tau = 5.0;
      params.ref.mirostat_eta = 0.1;
      params.ref.seed = _resolveSeed(seed);
      params.ref.grammar_str = nullptr;
      params.ref.grammar_root = nullptr;

      outStatus = malloc<bindings.LlamafuStreamStartStatus>();

      int result = bindings.LLAMAFU_ERROR_UNKNOWN;
      const int maxBusyRetries = 100; // At most 5 seconds of 50 ms waits.
      for (int attempt = 0;; attempt++) {
        outStatus.ref
          ..error = bindings.LLAMAFU_SUCCESS
          ..joinAttempted = false
          ..previousJoined = false
          ..started = false
          ..preJoinError = true;

        result = _bind.llamafuCompleteStreamEx(
          instance,
          params,
          nullptr,
          nullptr,
          outStatus,
        );

        // The serialized predecessor may still be winding down after a cancel.
        // Ask it to stop and retry briefly instead of failing the new
        // generation with a transient busy result.
        if (result != bindings.LLAMAFU_ERROR_STREAM_BUSY ||
            attempt >= maxBusyRetries ||
            _closed) {
          break;
        }
        _bind.llamafuCancelStream(instance);
        await Future.delayed(const Duration(milliseconds: 50));
      }

      if (result != 0) {
        // Report the native disposition instead of a bare error code so a
        // busy, undrained, or join-failed start is not mistaken for a
        // malformed request.
        throw Exception(
          'Stream start failed (error $result, '
          'joined=${outStatus.ref.previousJoined}, '
          'busy=${result == bindings.LLAMAFU_ERROR_STREAM_BUSY || result == bindings.LLAMAFU_ERROR_COMPLETION_BUSY})',
        );
      }
      if (!outStatus.ref.started) {
        throw Exception('Stream start returned success without starting');
      }

      outToken = malloc<Pointer<Utf8>>();
      outCompleted = malloc<Bool>();
      final assembler = Utf8Assembler();

      while (true) {
        // A paused consumer must not make the Dart side buffer without limit.
        // Stop polling entirely while paused; the native producer is credit
        // limited, so it blocks after the window instead of growing the queue,
        // and resumes draining on resume.
        await pauseGate.wait();

        outToken.value = nullptr;
        outCompleted.value = false;

        final pollResult =
            _bind.llamafuReadStreamToken(instance, outToken, outCompleted);

        final tokenPtr = outToken.value;
        if (tokenPtr != nullptr) {
          // Read raw bytes: a piece can end in the middle of a character.
          final bytes = tokenPtr.cast<Uint8>();
          var length = 0;
          while (bytes[length] != 0) {
            length++;
          }
          final token = assembler.add(bytes.asTypedList(length));
          _bind.llamafuFreeString(tokenPtr);
          if (token.isNotEmpty) controller.add(token);
        }

        if (outCompleted.value) {
          // Completion may carry a real error code, including UNKNOWN, so
          // only a clean success or the normal-completion sentinel is okay.
          if (pollResult != bindings.LLAMAFU_SUCCESS &&
              pollResult != bindings.LLAMAFU_ERROR_ABORTED) {
            throw Exception('Stream read failed (error $pollResult)');
          }
          break;
        }

        if (pollResult == bindings.LLAMAFU_ERROR_ABORTED) {
          break;
        }
        if (pollResult != bindings.LLAMAFU_SUCCESS &&
            pollResult != bindings.LLAMAFU_ERROR_UNKNOWN) {
          // A bounded native failure (for example a full token queue) must be
          // surfaced instead of being retried forever.
          throw Exception('Stream read failed (error $pollResult)');
        }

        // Yield whenever this poll delivered no token. This also covers a
        // defensive SUCCESS-without-token response so the loop cannot spin.
        if (tokenPtr == nullptr) {
          await Future.delayed(const Duration(milliseconds: 10));
        }
      }
      final rest = assembler.flush();
      if (rest.isNotEmpty) controller.add(rest);
    } catch (e) {
      // Ensure this generation's native worker is asked to stop before the
      // next generation starts. Do not advance the epoch here: a queued
      // successor may already be current.
      final Pointer<Void>? instance = _instance;
      if (instance != null) {
        _bind.llamafuCancelStream(instance);
      }
      controller.addError(e);
    } finally {
      if (outToken != null) malloc.free(outToken);
      if (outCompleted != null) malloc.free(outCompleted);
      if (outStatus != null) malloc.free(outStatus);
      if (promptPtr != null) malloc.free(promptPtr);
      if (paramsPtr != null) malloc.free(paramsPtr);
      if (identical(_activePauseGate, pauseGate)) {
        _activePauseGate = null;
      }
      pauseGate.dispose();
      _pollingSessions--;
      if (_closed && _pollingSessions == 0) {
        _freeNativeIfIdle();
      }
      await controller.close();
    }
  }

  void cancelStream() {
    // Invalidate a queued start that has not reached the native call yet and
    // request cancellation. The native request returns immediately; polling
    // observes completion and the worker is reaped by the next start or free.
    _generationEpoch++;
    // Wake a paused polling loop so it can observe the cancellation instead of
    // waiting for a resume that may never arrive.
    _activePauseGate?.resume();
    if (_closed) return;
    final instance = _instance;
    if (instance == null) return;
    _bind.llamafuCancelStream(instance);
  }

  bool isStreaming() {
    if (_closed) return false;
    final instance = _instance;
    if (instance == null) return false;
    return _bind.llamafuIsStreaming(instance);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _generationEpoch++;
    // A paused polling loop must wake and drain so the native worker can be
    // cancelled and released instead of keeping the handle forever.
    _activePauseGate?.resume();
    final instance = _instance;
    if (instance == null) return;
    if (_pollingSessions > 0) {
      // Request cancellation without joining. Keep the native handle alive
      // until the polling loop exits; its finally block then reaps and frees.
      _bind.llamafuCancelStream(instance);
    } else {
      _freeNativeIfIdle();
    }
  }

  void _freeNativeIfIdle() {
    if (!_closed || _pollingSessions > 0) return;
    final instance = _instance;
    if (instance == null) return;
    _releaseNative(instance);
  }

  /// Retries a release that the native side retained.
  ///
  /// Returns true when the native side confirmed that the handle is released
  /// (or was already released). Returns false when the handle is still retained
  /// or was consumed by an incomplete teardown; inspect [releaseError].
  bool retryRelease() {
    if (!_closed || _pollingSessions > 0) return false;
    final instance = _instance;
    if (instance == null) return _releaseError == null;
    // Only a retained or busy handle is safe to retry. A consumed handle has
    // already begun teardown and an unknown pointer was never proven to be ours.
    if (!(_releaseDisposition?.canRetry ?? false)) {
      return false;
    }
    _releaseNative(instance);
    return _instance == null;
  }

  /// Releases [instance] using the extended native contract.
  ///
  /// Ownership is cleared only when the native side confirms release. Retained,
  /// consumed and unknown results keep [_instance] so ownership cannot silently
  /// disappear; the closed state prevents any further inference call.
  void _releaseNative(Pointer<Void> instance) {
    final Pointer<bindings.LlamafuReleaseStatus> status;
    try {
      status = malloc<bindings.LlamafuReleaseStatus>();
    } on Object catch (_) {
      // Without a status buffer the native call cannot be made safely.
      _releaseError = bindings.LLAMAFU_ERROR_UNKNOWN;
      _releaseDisposition = bindings.ReleaseDisposition.unknown;
      return;
    }

    try {
      status.ref
        ..error = bindings.LLAMAFU_SUCCESS
        ..state = bindings.LLAMAFU_RELEASE_NONE
        ..joinAttempted = false
        ..previousJoined = false
        ..released = false
        ..retained = false;

      // `llamafu_free_checked_ex` is required by LlamafuBindings.init. There is
      // no supported older-library mode, so a failure here is a genuine native
      // fault, not a missing-symbol fallback. Keep ownership rather than
      // assuming a release that was never performed.
      final int result = _bind.llamafuFreeCheckedEx(instance, status);

      final disposition = bindings.releaseDispositionOf(status.ref);
      _releaseDisposition = disposition;
      if (disposition.isConfirmedRelease) {
        // Ownership is dropped only on a confirmed release.
        if (identical(_instance, instance)) {
          _instance = null;
        }
        _releaseError = null;
      } else if (disposition == bindings.ReleaseDisposition.retained ||
          disposition == bindings.ReleaseDisposition.busy) {
        // The handle is still ours (retained) or another release still owns the
        // transition (busy). Either way ownership cannot be dropped, and a
        // later retry is safe.
        _releaseError = result == bindings.LLAMAFU_SUCCESS
            ? bindings.LLAMAFU_ERROR_RELEASE_INCOMPLETE
            : result;
      } else if (disposition == bindings.ReleaseDisposition.consumed) {
        // Teardown started, so the pointer must never be used again. Keep it
        // so ownership cannot silently disappear, but record that release was
        // not confirmed. Public inference paths reject a closed handle.
        _releaseError = result == bindings.LLAMAFU_SUCCESS
            ? bindings.LLAMAFU_ERROR_RELEASE_INCOMPLETE
            : result;
      } else {
        // The native side could not prove ownership. Keep the pointer so it
        // cannot silently disappear, but it is never used for inference.
        _releaseError = result == bindings.LLAMAFU_SUCCESS
            ? bindings.LLAMAFU_ERROR_UNKNOWN_HANDLE
            : result;
      }
    } on Object catch (_) {
      // A Dart-side failure must never look like a confirmed release.
      _releaseError = bindings.LLAMAFU_ERROR_UNKNOWN;
      _releaseDisposition = bindings.ReleaseDisposition.unknown;
    } finally {
      malloc.free(status);
    }
  }
}

/// Pause gate for a single [Llamafu.completeStream] subscription.
///
/// While paused the polling loop waits instead of reading more tokens, so the
/// Dart side never grows without bound. The only buffering left is the bounded
/// native queue plus at most one token handed to the controller just before the
/// pause was observed.
class _StreamPauseGate {
  bool paused = false;
  Completer<void>? _waiters;

  void pause() {
    paused = true;
    _waiters ??= Completer<void>();
  }

  void resume() {
    paused = false;
    final Completer<void>? waiters = _waiters;
    _waiters = null;
    if (waiters != null && !waiters.isCompleted) {
      waiters.complete();
    }
  }

  /// Completes immediately when not paused, otherwise on the next [resume].
  Future<void> wait() async {
    final Completer<void>? waiters = _waiters;
    if (waiters != null) {
      await waiters.future;
    }
  }

  /// Releases any waiter when the polling loop ends, so cleanup cannot hang.
  void dispose() {
    paused = false;
    final Completer<void>? waiters = _waiters;
    _waiters = null;
    if (waiters != null && !waiters.isCompleted) {
      waiters.complete();
    }
  }
}
