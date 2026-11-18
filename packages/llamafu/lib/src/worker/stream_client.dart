import 'dart:async';
import 'dart:isolate';

import 'stream_protocol.dart';
import 'stream_worker.dart';

/// Outcome of [LlamafuStreamClient.close].
enum CloseStatus {
  /// The worker stopped and its required cleanup operations completed.
  ///
  /// The Stage 1 fake backend releases nothing. A native backend performs the
  /// actual release in its release hook; this status only claims that the hook
  /// and the preceding join returned successfully.
  closed,

  /// The worker could not stop the generation before the close timeout.
  ///
  /// If the worker can still make progress it keeps draining and will close
  /// later. If the client's outer timeout expires first, the client abandons
  /// the worker: `done` settles, but `isClosed` stays false and the worker may
  /// still own resources.
  timedOut,

  /// A required cleanup operation failed.
  ///
  /// The worker could not prove that the backend thread was joined or that
  /// backend resources were released. The handle may remain allocated.
  cleanupFailed,

  /// The worker isolate died before it could close.
  terminated,
}

/// The worker isolate terminated unexpectedly.
class WorkerTerminatedException implements Exception {
  /// Creates a termination error with a human-readable [message].
  WorkerTerminatedException(this.message);

  /// Explanation of the termination.
  final String message;

  @override
  String toString() => 'WorkerTerminatedException: $message';
}

/// The worker did not acknowledge close before the client's outer timeout.
///
/// The worker may still be blocked in a native operation and may still own
/// resources. The client abandons it without claiming that cleanup succeeded.
class WorkerCloseTimeoutException implements Exception {
  /// Creates a close-timeout error with a human-readable [message].
  WorkerCloseTimeoutException(this.message);

  /// Explanation of the timeout.
  final String message;

  @override
  String toString() => 'WorkerCloseTimeoutException: $message';
}

/// The worker reported that cleanup failed while the client still owned work.
///
/// A generation stream that is still open receives this instead of a silent
/// success, because the worker could not prove the backend was joined or
/// released.
class WorkerCleanupException implements Exception {
  /// Creates a cleanup error with a human-readable [message].
  WorkerCleanupException(this.message);

  /// Explanation of the failed cleanup.
  final String message;

  @override
  String toString() => 'WorkerCleanupException: $message';
}

/// The worker rejected a generation request (busy, stale or duplicate id).
class WorkerRequestException implements Exception {
  /// Creates a rejection for [generationId] with a human-readable [reason].
  WorkerRequestException(this.generationId, this.reason, {this.kind});

  /// Generation the rejected request referred to.
  final int generationId;

  /// Why the request was rejected.
  final String reason;

  /// Structured rejection category when known.
  ///
  /// A rejection always means that no generation was accepted, so the same id
  /// remains retryable unless an earlier accepted request already consumed it.
  final FailureKind? kind;

  @override
  String toString() => 'WorkerRequestException($generationId): $reason';
}

/// A generation reached completion with a non-success error code.
class WorkerGenerationException implements Exception {
  /// Creates an error for [generationId] with the backend [errorCode].
  WorkerGenerationException(this.generationId, this.errorCode);

  /// Generation that failed.
  final int generationId;

  /// Backend error code.
  final int errorCode;

  @override
  String toString() =>
      'WorkerGenerationException($generationId): error $errorCode';
}

/// The client's bounded delivery buffer overflowed while the consumer paused.
///
/// The worker never exceeds the configured outstanding-batch window, so this is
/// a defensive error: it means a misbehaving worker delivered more unacknowledged
/// batches than the client can hold. The generation is cancelled and the stream
/// fails explicitly instead of growing without bound or silently dropping text.
class WorkerBufferOverflowException implements Exception {
  /// Creates an overflow error for [generationId].
  WorkerBufferOverflowException(this.generationId, this.limit);

  /// Generation whose delivery buffer overflowed.
  final int generationId;

  /// Maximum number of unacknowledged batches the client may hold.
  final int limit;

  @override
  String toString() =>
      'WorkerBufferOverflowException($generationId): more than $limit '
      'unacknowledged batches';
}

/// The model could not be loaded by the worker.
class WorkerOpenException implements Exception {
  /// Creates an open error with a human-readable [message].
  WorkerOpenException(this.message);

  /// Reason the handle could not be loaded.
  final String message;

  @override
  String toString() => 'WorkerOpenException: $message';
}

/// UI-side handle for the background inference worker.
///
/// This is the only object the UI isolate talks to. It exposes no native
/// pointers or FFI bindings; every native operation happens inside the worker
/// isolate.
class LlamafuStreamClient {
  LlamafuStreamClient._(
    this._isolate,
    this._eventsPort,
    this._errorPort,
    this._exitPort,
    this._outerCloseTimeout,
    int maxOutstandingBatches,
  ) : _maxOutstandingBatches = maxOutstandingBatches.clamp(
          1,
          maxOutstandingBatchesLimit,
        ) {
    _eventsPort.listen(_onEventMessage);
    _errorPort.listen(_onIsolateError);
    _exitPort.listen(_onIsolateExit);

    // Mark the handshake future as handled so an early worker death does not
    // surface as an unhandled asynchronous error.
    _ready.future.then<void>((SendPort _) {}, onError: (Object _) {});
  }

  /// Spawns the worker isolate. Call [open] before [generate].
  static Future<LlamafuStreamClient> spawn({
    Duration pollInterval = const Duration(milliseconds: 8),
    int maxTokensPerBatch = 32,
    int maxBatchBytes = 8192,
    int maxOutstandingBatches = defaultMaxOutstandingBatches,
    Duration closeTimeout = const Duration(seconds: 2),
    Duration? outerCloseTimeout,
    Duration handshakeDelay = Duration.zero,
    Duration openDelay = Duration.zero,
    Duration? crashAfter,
    bool blockAfterCloseTimeout = false,
    FakeBackendConfig? fakeBackend,
  }) async {
    final Duration outerTimeout =
        outerCloseTimeout ?? closeTimeout + const Duration(seconds: 5);
    final ReceivePort events = ReceivePort();
    final ReceivePort errors = ReceivePort();
    final ReceivePort exits = ReceivePort();

    final Isolate isolate;
    try {
      isolate = await Isolate.spawn<WorkerBootstrap>(
        llamafuWorkerMain,
        WorkerBootstrap(
          events: events.sendPort,
          pollInterval: pollInterval,
          maxTokensPerBatch: maxTokensPerBatch,
          maxBatchBytes: maxBatchBytes,
          maxOutstandingBatches: maxOutstandingBatches,
          closeTimeout: closeTimeout,
          handshakeDelay: handshakeDelay,
          openDelay: openDelay,
          crashAfter: crashAfter,
          blockAfterCloseTimeout: blockAfterCloseTimeout,
          fakeBackend: fakeBackend,
        ),
        debugName: 'llamafu-stream-worker',
        errorsAreFatal: true,
      );
    } on Object {
      events.close();
      errors.close();
      exits.close();
      rethrow;
    }

    isolate.addErrorListener(errors.sendPort);
    isolate.addOnExitListener(exits.sendPort);

    return LlamafuStreamClient._(
      isolate,
      events,
      errors,
      exits,
      outerTimeout,
      maxOutstandingBatches,
    );
  }

  final Isolate _isolate;
  final ReceivePort _eventsPort;
  final ReceivePort _errorPort;
  final ReceivePort _exitPort;
  final Duration _outerCloseTimeout;

  /// Maximum unacknowledged batches the client may hold for a paused consumer.
  ///
  /// This matches the worker's clamped window, so a paused consumer can never
  /// make the client buffer more than the worker is allowed to have in flight.
  final int _maxOutstandingBatches;

  final Completer<SendPort> _ready = Completer<SendPort>();
  final Completer<void> _done = Completer<void>();
  final StreamController<WorkerEvent> _eventController =
      StreamController<WorkerEvent>.broadcast();
  final StreamController<int> _reapedController =
      StreamController<int>.broadcast();

  final Map<int, _ClientStream> _streams = <int, _ClientStream>{};

  /// Ids reserved for a generation that has not reached a terminal event.
  final Set<int> _issuedIds = <int>{};

  /// Ids whose consumer subscription was cancelled and is awaiting an ack.
  final Set<int> _cancelPendingIds = <int>{};

  SendPort? _requests;
  Completer<void>? _openCompleter;
  Completer<CloseStatus>? _closeCompleter;
  Future<CloseStatus>? _closeFuture;
  CloseStatus? _closeResult;

  /// Highest id the worker confirmed with [Started].
  int _highestStartedId = 0;

  bool _opened = false;
  bool _closing = false;
  bool _fullyClosed = false;
  bool _terminated = false;
  bool _closeTimedOut = false;
  bool _abandoned = false;
  String? _cleanupError;
  String? _cancelError;
  String? _workerFault;
  Timer? _abandonTimer;

  /// Raw event stream, useful for diagnostics and ordering tests.
  Stream<WorkerEvent> get events => _eventController.stream;

  /// Generation ids whose backend thread has actually been joined.
  Stream<int> get reaped => _reapedController.stream;

  /// Whether the handle has been loaded.
  bool get isOpen => _opened;

  /// Whether the worker reported a terminal event and no further work is
  /// possible.
  ///
  /// This is **not** a success flag: it is also true after a cleanup failure.
  /// Use [isCleanupFailed] or [cleanupError] to distinguish a clean close
  /// from a failed one, and [isAbandoned] for a worker the client stopped
  /// waiting for.
  bool get isClosed => _fullyClosed;

  /// Whether the worker reported that cleanup failed.
  ///
  /// When true, the backend thread may not have been joined and the handle may
  /// still be allocated.
  bool get isCleanupFailed => _cleanupError != null;

  /// Whether the worker isolate died unexpectedly.
  bool get isTerminated => _terminated;

  /// Whether the close request timed out.
  bool get closeTimedOut => _closeTimedOut;

  /// Whether the client abandoned a worker that did not answer close in time.
  ///
  /// An abandoned worker may still be blocked in native code and may still own
  /// resources. The client does not claim that it closed and does not kill it.
  bool get isAbandoned => _abandoned;

  /// Why the last close reported [CloseStatus.cleanupFailed], when it did.
  String? get cleanupError => _cleanupError;

  /// Why the backend could not carry out the most recent cancellation, when it
  /// failed.
  String? get cancelError => _cancelError;

  /// The most recent worker-side fault that was not tied to a generation.
  String? get workerFault => _workerFault;

  /// Completes when the worker has fully closed, died, or been abandoned after
  /// a close timeout.
  Future<void> get done => _done.future;

  // ---------------------------------------------------------------------------
  // Public operations
  // ---------------------------------------------------------------------------

  /// Loads the model inside the worker isolate.
  Future<void> open({
    required String modelPath,
    int threads = 4,
    int contextSize = 512,
  }) {
    if (_terminated) {
      return Future<void>.error(
        WorkerTerminatedException('worker is terminated'),
      );
    }
    if (_opened) {
      return Future<void>.error(StateError('client is already open'));
    }
    if (_closing || _fullyClosed) {
      return Future<void>.error(StateError('client is closing'));
    }
    if (_openCompleter != null) {
      return Future<void>.error(StateError('open is already in progress'));
    }

    final Completer<void> completer = Completer<void>();
    _openCompleter = completer;
    _ready.future.then((SendPort requests) {
      if (completer.isCompleted) {
        return;
      }
      requests.send(OpenRequest(
        modelPath: modelPath,
        threads: threads,
        contextSize: contextSize,
      ));
    }).catchError((Object error) {
      // A failed handshake must clear the in-progress marker; otherwise every
      // later open is rejected as "already in progress" even though none is.
      if (identical(_openCompleter, completer)) {
        _openCompleter = null;
      }
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    });
    return completer.future;
  }

  /// Starts generation [id] and returns its text stream.
  ///
  /// [id] must be positive and increase with every accepted generation. The id
  /// is reserved when the stream is first listened to, so an unlistened call
  /// leaves no state behind. Reusing a started, issued or cancel-pending id is
  /// rejected locally before the worker sees it.
  ///
  /// Delivery is credit-based. The client acknowledges a batch only after it
  /// has handed the text to the consumer. While the subscription is paused it
  /// holds at most the worker's outstanding-batch window and acknowledges
  /// nothing, so the worker stops producing and memory stays bounded. Resuming
  /// forwards the held batches in order and releases their credit.
  Stream<String> generate({
    required int id,
    required String prompt,
    int maxTokens = 256,
    double temperature = 0.8,
  }) {
    if (_terminated) {
      return Stream<String>.error(
        WorkerTerminatedException('worker is terminated'),
      );
    }
    if (_closing || _fullyClosed) {
      return Stream<String>.error(StateError('client is closing'));
    }
    if (!_opened) {
      return Stream<String>.error(StateError('client is not open'));
    }
    if (id <= 0) {
      return Stream<String>.error(
        WorkerRequestException(
          id,
          'generation id must be positive',
          kind: FailureKind.invalidId,
        ),
      );
    }
    if (_isReserved(id)) {
      return Stream<String>.error(
        WorkerRequestException(
          id,
          'duplicate generation id',
          kind: FailureKind.duplicate,
        ),
      );
    }
    if (id <= _highestStartedId) {
      return Stream<String>.error(
        WorkerRequestException(
          id,
          'stale generation id: a later generation already started',
          kind: FailureKind.stale,
        ),
      );
    }

    final StreamController<String> controller = StreamController<String>();
    final _ClientStream stream =
        _ClientStream(id, controller, _maxOutstandingBatches);

    controller.onListen = () {
      if (_terminated || _closing || _fullyClosed) {
        controller.addError(StateError('client is closing'));
        unawaited(controller.close());
        return;
      }
      if (_isReserved(id)) {
        controller.addError(
          WorkerRequestException(
            id,
            'duplicate generation id',
            kind: FailureKind.duplicate,
          ),
        );
        unawaited(controller.close());
        return;
      }
      final SendPort? requests = _requests;
      if (requests == null) {
        controller.addError(
          WorkerTerminatedException('worker is not ready'),
        );
        unawaited(controller.close());
        return;
      }

      _issuedIds.add(id);
      _streams[id] = stream;
      requests.send(StartRequest(
        id: id,
        prompt: prompt,
        maxTokens: maxTokens,
        temperature: temperature,
      ));
    };

    controller.onPause = stream.pause;

    controller.onResume = () {
      if (!identical(_streams[id], stream)) {
        return;
      }
      stream.resume(_requests);
    };

    controller.onCancel = () {
      // The subscriber went away. This is not the same as the user pressing
      // Stop: the stream is gone, so remember that a cancel acknowledgement is
      // pending and never let the old stream reach a newer generation.
      if (identical(_streams[id], stream)) {
        _streams.remove(id);
        _cancelPendingIds.add(id);
        stream.dropHeld();
        _sendCancel(id);
      }
    };

    return controller.stream;
  }

  /// Requests cancellation of [id], as when the user presses Stop.
  ///
  /// The generation's stream stays registered and receives its terminal event.
  /// This is different from cancelling the stream subscription, which removes
  /// the stream and sends the cancel on the consumer's behalf. Never waits for
  /// the worker.
  ///
  /// A stop for an id that is not yet reserved is sent once but not remembered:
  /// it must not cancel a generation created later with the same id.
  ///
  /// Any batches held for a paused consumer are dropped: the caller asked to
  /// stop, so those unacknowledged tokens are no longer wanted. They are not
  /// acknowledged; the cancel request makes the worker drain without waiting
  /// for credit.
  void cancel(int id) {
    final _ClientStream? stream = _streams[id];
    if (stream != null) {
      // A paused consumer has no use for already-received text, and keeping it
      // would only delay the cancel. A live consumer still receives text that
      // the backend produces before it observes the stop.
      if (stream.isPaused) {
        stream.discardPending();
      } else {
        stream.dropHeld();
      }
    }
    _sendCancel(id);
  }

  /// Asks the worker to stop, drain, join and release the backend.
  ///
  /// Every close path settles a pending [open]. Repeated calls return the same
  /// already-settled status; they never hang on an old future.
  Future<CloseStatus> close() {
    final CloseStatus? settled = _closeResult;
    if (settled != null) {
      return Future<CloseStatus>.value(settled);
    }

    // Every concurrent caller shares the same timeout-wrapped future. Returning
    // the bare completer here would let a second caller hang forever when the
    // first caller's outer timeout is what settles the close.
    final Future<CloseStatus>? existing = _closeFuture;
    if (existing != null) {
      return existing;
    }

    final Completer<CloseStatus> completer = Completer<CloseStatus>();
    _closeCompleter = completer;
    final Future<CloseStatus> future = completer.future;
    _closeFuture = future;
    _closing = true;
    // Closing is not a pause: already-held batches are abandoned rather than
    // delivered later, and they are never acknowledged. The worker drains its
    // own queue and reports a terminal event.
    for (final _ClientStream stream in _streams.values) {
      if (stream.isPaused) {
        stream.discardPending();
      } else {
        stream.dropHeld();
      }
    }

    if (_terminated) {
      _settleClose(CloseStatus.terminated);
      return completer.future;
    }
    if (_fullyClosed) {
      _settleClose(CloseStatus.closed);
      return completer.future;
    }

    final SendPort? requests = _requests;
    if (requests == null) {
      // The worker never became ready, so it cannot own a handle yet. Settle
      // any pending open before the event port is closed.
      if (!_ready.isCompleted) {
        _ready.completeError(
          WorkerTerminatedException('client closed before the worker was '
              'ready'),
        );
      }
      _failPendingOpen(
        WorkerOpenException('client closed before the worker became ready'),
      );
      _fullyClosed = true;
      _settleClose(CloseStatus.closed);
      _completeDone();
      _cleanup(kill: true);
      return completer.future;
    }

    requests.send(const CloseRequest());
    // Independent abandonment timer. It is deliberately not derived from the
    // close future: an inner CloseTimeout settles close() but must never
    // disable abandonment, because the worker can still be blocked in
    // synchronous native work after acknowledging the timeout.
    _abandonTimer = Timer(_outerCloseTimeout, _abandonAfterCloseTimeout);
    return future;
  }

  /// Test-only: kills the isolate as if it crashed.
  void debugKill() {
    _isolate.kill(priority: Isolate.immediate);
  }

  /// Test-only: handles [event] exactly as if the worker had delivered it.
  ///
  /// This exists to exercise defensive terminal handling (for example a cleanup
  /// failure while a generation is still open) that the real worker ordering
  /// cannot produce deterministically. It is compiled out of release builds by
  /// the `assert`, so it can never become an accidental production event path.
  void debugDeliverEvent(WorkerEvent event) {
    assert(() {
      _handle(event);
      return true;
    }());
  }

  // ---------------------------------------------------------------------------
  // Event handling
  // ---------------------------------------------------------------------------

  void _onEventMessage(Object? message) {
    if (message is Ready) {
      if (_ready.isCompleted) {
        return;
      }
      _requests = message.requests;
      _ready.complete(message.requests);
      return;
    }
    if (message is! WorkerEvent) {
      return;
    }

    if (!_eventController.isClosed) {
      _eventController.add(message);
    }
    _handle(message);
  }

  void _handle(WorkerEvent event) {
    switch (event) {
      case Ready():
        break;
      case Opening():
        break;
      case Opened():
        _opened = true;
        final Completer<void>? completer = _openCompleter;
        _openCompleter = null;
        if (completer != null && !completer.isCompleted) {
          completer.complete();
        }
      case OpenFailed(:final String message):
        _failPendingOpen(WorkerOpenException(message));
      case Started(:final int id):
        if (id > _highestStartedId) {
          _highestStartedId = id;
        }
      case Tokens(:final int id, :final String text, :final int seq):
        final _ClientStream? stream = _streams[id];
        if (stream == null) {
          // The consumer is gone or the generation is no longer owned. The
          // cancel/close request already makes the worker bypass the credit
          // window, so no acknowledgement is owed here.
          break;
        }
        final Tokens batch = Tokens(id, text, seq);
        if (stream.isDiscarding) {
          // The consumer asked to stop while paused. The worker is draining
          // without waiting for credit, so discard without acknowledging.
          break;
        }
        if (stream.isPaused) {
          if (!stream.hold(batch)) {
            _onDeliveryOverflow(stream);
          }
          break;
        }
        stream.deliver(batch, _requests);
      case Completed(:final int id, :final int errorCode):
        _issuedIds.remove(id);
        _cancelPendingIds.remove(id);
        _finishGeneration(id, errorCode);
      case Reaped(:final int id):
        if (!_reapedController.isClosed) {
          _reapedController.add(id);
        }
      case Cancelled(:final int id, :final bool started):
        if (started) {
          // The generation is still running; its Completed event follows. A
          // paused consumer no longer wants the drained output, so stop
          // buffering it. A live consumer keeps receiving it.
          final _ClientStream? stream = _streams[id];
          if (stream != null && stream.isPaused) {
            stream.discardPending();
          }
          _cancelPendingIds.remove(id);
          break;
        }
        final bool startInFlight =
            _issuedIds.contains(id) || _streams.containsKey(id);
        if (startInFlight) {
          // This acknowledgement was produced before the worker accepted the
          // start request. It cannot decide the later generation; Started or
          // Failed is authoritative.
          break;
        }
        // No generation exists for this id. Never destroy a controller that
        // could belong to a different, newer generation.
        _cancelPendingIds.remove(id);
      case CancelFailed(:final int id, :final String message):
        // The backend could not stop the generation. It keeps running and the
        // worker keeps ownership; never report this as a successful stop.
        _cancelError = message;
        _cancelPendingIds.remove(id);
      case WorkerFault(:final String message):
        _workerFault = message;
      case Failed(:final int id, :final String reason, :final FailureKind kind):
        _issuedIds.remove(id);
        _cancelPendingIds.remove(id);
        final _ClientStream? stream = _streams.remove(id);
        if (stream != null) {
          stream.dropHeld();
          stream.controller.addError(
            WorkerRequestException(id, reason, kind: kind),
          );
          unawaited(stream.controller.close());
        }
      case CloseTimeout():
        _closeTimedOut = true;
        _settleClose(CloseStatus.timedOut);
      case CleanupFailed(:final String message):
        _onCleanupFailed(message);
      case Closed():
        _onClosed();
    }
  }

  /// Fails a stream whose bounded held-batch buffer was exceeded.
  ///
  /// This should be unreachable with a conforming worker: the worker stops at
  /// the same window. It exists so a protocol violation produces an explicit
  /// error instead of unbounded growth or silent loss.
  void _onDeliveryOverflow(_ClientStream stream) {
    _streams.remove(stream.id);
    _cancelPendingIds.add(stream.id);
    stream.discardPending();
    stream.controller.addError(
      WorkerBufferOverflowException(stream.id, _maxOutstandingBatches),
    );
    unawaited(stream.controller.close());
    _sendCancel(stream.id);
  }

  void _finishGeneration(int id, int errorCode) {
    final _ClientStream? stream = _streams.remove(id);
    if (stream == null) {
      return;
    }
    // The generation is already complete, so held text is no longer credit-
    // bearing. Deliver it in order before the terminal event rather than
    // dropping tokens that the worker already produced.
    stream.flushHeld();
    if (errorCode != workerSuccess && errorCode != workerAborted) {
      stream.controller.addError(WorkerGenerationException(id, errorCode));
    }
    unawaited(stream.controller.close());
  }

  void _onClosed() {
    if (_fullyClosed || _abandoned || _terminated) {
      return;
    }
    _fullyClosed = true;
    _opened = false;
    _cancelAbandonTimer();

    _failPendingOpen(
      WorkerOpenException('worker closed before open completed'),
    );

    // A generation that never received Completed is a failure, not a silent
    // success: the worker closed while it was still owned.
    _failPendingStreams(
      WorkerTerminatedException('worker closed before generation completed'),
    );

    _settleClose(CloseStatus.closed);
    _completeDone();
    // Acknowledge the terminal event so the worker can leave its inbox wait,
    // then release the client ports. Terminal delivery is already complete, so
    // the isolate cannot outrun this event.
    _requests?.send(const CloseAck());
    _cleanup(kill: true);
  }

  void _onCleanupFailed(String message) {
    if (_fullyClosed || _abandoned || _terminated) {
      return;
    }
    _fullyClosed = true;
    _opened = false;
    _cleanupError = message;
    _cancelAbandonTimer();

    _failPendingOpen(
      WorkerOpenException('worker cleanup failed: $message'),
    );

    _failPendingStreams(WorkerCleanupException(
      'worker cleanup failed while the generation was still open: $message',
    ));

    _settleClose(CloseStatus.cleanupFailed);
    _completeDone();
    _requests?.send(const CloseAck());
    _cleanup(kill: true);
  }

  /// Errors and closes every generation stream that is still registered.
  ///
  /// Used only for terminal states where the generation can no longer finish
  /// normally. Normal completions remove their controller first, so this never
  /// produces a duplicate terminal event.
  void _failPendingStreams(Object error) {
    final List<_ClientStream> streams = _streams.values.toList();
    _streams.clear();
    for (final _ClientStream stream in streams) {
      stream.dropHeld();
      stream.controller.addError(error);
      unawaited(stream.controller.close());
    }
    _issuedIds.clear();
    _cancelPendingIds.clear();
  }

  void _onIsolateError(Object? error) {
    _terminate('worker isolate error: $error');
  }

  void _onIsolateExit(Object? _) {
    if (_fullyClosed || _terminated || _abandoned) {
      return;
    }
    // The worker keeps its inbox open after sending Closed/CleanupFailed and
    // only exits after the client acknowledges it. Therefore an exit observed
    // before a terminal event is a genuine unexpected death; no grace turn is
    // needed or safe.
    if (_closing) {
      _terminate('worker isolate exited before reporting a clean close');
      return;
    }
    _terminate('worker isolate exited unexpectedly');
  }

  /// Settles every public future when the worker cannot acknowledge close.
  ///
  /// This does not claim that the worker closed or released resources. It stops
  /// waiting, fails the pending open and generations with a timeout error,
  /// completes [done], and closes the client ports. The isolate is deliberately
  /// not killed because it may still be inside native cleanup.
  void _abandonAfterCloseTimeout() {
    if (_fullyClosed ||
        _terminated ||
        _abandoned ||
        _closeResult == CloseStatus.closed ||
        _closeResult == CloseStatus.cleanupFailed ||
        _closeResult == CloseStatus.terminated) {
      return;
    }

    _abandoned = true;
    _closeTimedOut = true;
    _opened = false;
    _cancelAbandonTimer();
    _settleClose(CloseStatus.timedOut);

    final WorkerCloseTimeoutException error = WorkerCloseTimeoutException(
      'worker did not acknowledge close within $_outerCloseTimeout; '
      'it may still be blocked and may still own native resources',
    );
    _failPendingOpen(error);
    _failPendingStreams(error);

    _completeDone();
    _cleanup(kill: false);
  }

  void _terminate(String message) {
    if (_terminated || _abandoned) {
      return;
    }
    _terminated = true;
    _opened = false;
    _cancelAbandonTimer();

    final WorkerTerminatedException error = WorkerTerminatedException(message);

    if (!_ready.isCompleted) {
      _ready.completeError(error);
    }
    _failPendingOpen(error);
    _failPendingStreams(error);

    _settleClose(CloseStatus.terminated);
    _completeDone();
    _cleanup(kill: false);
  }

  bool _isReserved(int id) =>
      _issuedIds.contains(id) ||
      _cancelPendingIds.contains(id) ||
      _streams.containsKey(id);

  void _failPendingOpen(Object error) {
    final Completer<void>? completer = _openCompleter;
    _openCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.completeError(error);
    }
  }

  void _settleClose(CloseStatus status) {
    if (_closeResult != null) {
      return;
    }
    _closeResult = status;
    // The abandonment timer must survive an inner CloseTimeout. Only a genuine
    // terminal outcome proves the worker can no longer be blocked.
    if (status != CloseStatus.timedOut) {
      _cancelAbandonTimer();
    }
    final Completer<CloseStatus>? completer = _closeCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(status);
    }
  }

  void _cancelAbandonTimer() {
    _abandonTimer?.cancel();
    _abandonTimer = null;
  }

  void _sendCancel(int id) {
    final SendPort? requests = _requests;
    if (requests == null) {
      return;
    }
    requests.send(CancelRequest(id));
  }

  void _completeDone() {
    if (!_done.isCompleted) {
      _done.complete();
    }
  }

  void _cleanup({required bool kill}) {
    if (!_eventController.isClosed) {
      unawaited(_eventController.close());
    }
    if (!_reapedController.isClosed) {
      unawaited(_reapedController.close());
    }
    _eventsPort.close();
    _errorPort.close();
    _exitPort.close();
    if (kill) {
      _isolate.kill(priority: Isolate.beforeNextEvent);
    }
  }
}

/// One generation stream plus its bounded, credit-bearing delivery buffer.
///
/// A batch is acknowledged only after it is handed to the consumer. While the
/// subscription is paused, batches are held unacknowledged; the worker's window
/// stops production at the same bound, so the list can never exceed
/// [maxHeldBatches] with a conforming worker.
class _ClientStream {
  _ClientStream(this.id, this.controller, this.maxHeldBatches);

  final int id;
  final StreamController<String> controller;
  final int maxHeldBatches;
  final List<Tokens> _held = <Tokens>[];
  bool _paused = false;
  bool _discarding = false;

  bool get isPaused => _paused;

  /// Whether incoming batches are being dropped because the consumer stopped.
  bool get isDiscarding => _discarding;

  void pause() {
    _paused = true;
  }

  /// Stops buffering and drops everything already held.
  ///
  /// Used when a paused consumer cancels or closes. No batch is acknowledged:
  /// the worker's cancel/close path drains without waiting for credit.
  void discardPending() {
    _held.clear();
    _discarding = true;
  }

  /// Forwards every held batch in order and releases its credit.
  void resume(SendPort? requests) {
    _paused = false;
    while (_held.isNotEmpty) {
      final Tokens batch = _held.removeAt(0);
      controller.add(batch.text);
      requests?.send(AckTokens(batch.id, batch.seq));
    }
  }

  /// Delivers one batch to a listening consumer and acknowledges it.
  void deliver(Tokens batch, SendPort? requests) {
    controller.add(batch.text);
    requests?.send(AckTokens(batch.id, batch.seq));
  }

  /// Holds one batch without acknowledging it.
  ///
  /// Returns false when the configured bound would be exceeded.
  bool hold(Tokens batch) {
    if (_held.length >= maxHeldBatches) {
      return false;
    }
    _held.add(batch);
    return true;
  }

  /// Delivers held text without acknowledging it.
  ///
  /// Used only when the generation is already complete, so no further credit is
  /// needed and no token may be lost.
  void flushHeld() {
    for (final Tokens batch in _held) {
      controller.add(batch.text);
    }
    _held.clear();
  }

  /// Discards held text without acknowledging it.
  void dropHeld() {
    _held.clear();
  }
}
