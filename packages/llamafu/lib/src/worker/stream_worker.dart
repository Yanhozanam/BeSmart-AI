import 'dart:async';
import 'dart:convert';
import 'dart:io' show sleep;
import 'dart:isolate';

import 'stream_protocol.dart';

/// Entry point of the background isolate that owns the native handle.
///
/// Stage 1 uses a fake backend. This isolate performs no FFI calls and the
/// production application does not use it yet.
void llamafuWorkerMain(WorkerBootstrap bootstrap) {
  _StreamWorker(bootstrap).start();
}

/// States of the worker.
///
/// Reaping and releasing are deliberately not states: they are transition
/// points that are only reported after they complete.
enum _State { unopened, opening, idle, running, closed }

class _StreamWorker {
  _StreamWorker(this._bootstrap)
      : _backend =
            _FakeBackend(_bootstrap.fakeBackend ?? const FakeBackendConfig());

  final WorkerBootstrap _bootstrap;
  final _Backend _backend;
  final ReceivePort _inbox = ReceivePort();

  _State _state = _State.unopened;

  /// Generation currently producing tokens, or 0 when idle.
  int _activeId = 0;

  /// Highest generation id whose backend start actually succeeded.
  ///
  /// It is not advanced by receiving a request or by a failed start, so a
  /// failed start leaves its id retryable.
  int _highestStartedId = 0;

  /// Last generation that completed but may not have been reaped yet.
  int _lastCompletedId = 0;
  bool _lastReaped = true;

  bool _closing = false;
  bool _closeTimedOut = false;

  /// Whether a previous failed open left resources that could not be released.
  ///
  /// A retry is refused until cleanup succeeds so a new open cannot overwrite a
  /// partially allocated handle.
  bool _openCleanupFailed = false;

  /// Set when a backend reports a transition that violates the join invariant.
  ///
  /// A faulted worker refuses new generations until it is closed, because the
  /// pending join ownership cannot be reconstructed safely.
  String? _lifecycleFault;

  Timer? _handshakeTimer;
  Timer? _openTimer;
  Timer? _pollTimer;
  Timer? _closeTimer;
  int _pollTicks = 0;

  /// Clamped ack/credit window: at most this many batches may be unacknowledged.
  late final int _maxOutstandingBatches = _bootstrap.maxOutstandingBatches.clamp(
    1,
    maxOutstandingBatchesLimit,
  );

  /// Batch sequence of the last [Tokens] event for the active generation.
  int _nextBatchSeq = 0;

  /// Highest batch sequence the consumer has acknowledged.
  int _ackedSeq = 0;

  /// Whether the consumer has asked to stop the active generation.
  bool _cancelRequested = false;

  /// A poll result whose text did not fit in the current batch budget.
  _PollResult? _pendingPoll;

  /// Whether a terminal event was sent and the worker is waiting for [CloseAck]
  /// before letting its isolate exit. This makes terminal delivery ordering
  /// deterministic.
  bool _closeAckPending = false;

  /// Guards [_finishClose] against re-entry.
  bool _closeFinished = false;

  int get _outstandingBatches => _nextBatchSeq - _ackedSeq;

  SendPort get _events => _bootstrap.events;

  void start() {
    _inbox.listen(_onMessage);

    final Duration? crashAfter = _bootstrap.crashAfter;
    if (crashAfter != null) {
      Timer(crashAfter, () {
        throw StateError('stage 1 fake isolate crash');
      });
    }

    final Duration delay = _bootstrap.handshakeDelay;
    if (delay <= Duration.zero) {
      _events.send(Ready(_inbox.sendPort));
      return;
    }
    _handshakeTimer = Timer(delay, () {
      _handshakeTimer = null;
      if (_closing) {
        return;
      }
      _events.send(Ready(_inbox.sendPort));
    });
  }

  // ---------------------------------------------------------------------------
  // Message handling
  // ---------------------------------------------------------------------------

  void _onMessage(Object? message) {
    if (message is! WorkerRequest) {
      return;
    }
    try {
      switch (message) {
        case OpenRequest():
          _onOpen(message);
        case StartRequest():
          _onStart(message);
        case AckTokens():
          _onAck(message);
        case CancelRequest():
          _onCancel(message);
        case CloseRequest():
          _onClose();
        case CloseAck():
          if (_closeAckPending) {
            _closeAckPending = false;
            _inbox.close();
          }
      }
    } on Object catch (error) {
      // A malformed request must not kill the worker isolate. Report it without
      // attributing it to a generation id that it may not belong to.
      _events.send(WorkerFault('worker request failed: $error'));
      if (_state == _State.running) {
        _safeCancel(_activeId, 'request recovery');
        _complete(workerErrorUnknown);
      }
    }
  }

  void _onOpen(OpenRequest request) {
    if (_closing) {
      _events.send(const OpenFailed('worker is closing'));
      return;
    }
    if (_state != _State.unopened) {
      _events.send(const OpenFailed('worker is already open'));
      return;
    }
    if (_openCleanupFailed) {
      _events.send(const OpenFailed(
        'previous failed open was not cleaned up; close the worker first',
      ));
      return;
    }

    // Announce the opening state before every attempt. A test can then close or
    // kill the worker deterministically while the backend open is in progress.
    _state = _State.opening;
    _events.send(const Opening());

    final Duration delay = _bootstrap.openDelay;
    if (delay <= Duration.zero) {
      _performOpen(request);
      return;
    }

    _openTimer = Timer(delay, () {
      _openTimer = null;
      if (_closing || _state != _State.opening) {
        return;
      }
      _performOpen(request);
    });
  }

  void _performOpen(OpenRequest request) {
    try {
      _backend.open(request);
      _openCleanupFailed = false;
      _state = _State.idle;
      _events.send(const Opened());
    } on Object catch (error) {
      _state = _State.unopened;

      // A failed open may have allocated a partial handle. Release it before a
      // retry so the next open cannot overwrite it. A release failure keeps the
      // worker unopened and blocks retries until cleanup can be proven.
      final _CloseResult cleanup = _releaseAfterFailedOpen();
      if (cleanup.error != null || !cleanup.isConfirmedRelease) {
        _openCleanupFailed = true;
        _events.send(OpenFailed(
          '$error; partial open cleanup failed: '
          '${cleanup.error ?? cleanup.disposition.name}',
        ));
        return;
      }
      _openCleanupFailed = false;
      _events.send(OpenFailed('$error'));
    }
  }

  _CloseResult _releaseAfterFailedOpen() {
    try {
      return _backend.release(joinPending: false);
    } on Object catch (error) {
      // A throw proves nothing about the handle, so ownership is unproven and
      // must not be treated as released or retryable.
      return _CloseResult(
        error: '$error',
        disposition: _ReleaseDisposition.unknown,
      );
    }
  }

  void _onStart(StartRequest request) {
    final int id = request.id;

    if (_closing) {
      _sendFailed(id, 'worker is closing', FailureKind.closing);
      return;
    }
    if (_lifecycleFault != null) {
      _sendFailed(
        id,
        'worker lifecycle is faulted: $_lifecycleFault',
        FailureKind.backendStart,
      );
      return;
    }
    if (_state == _State.unopened || _state == _State.opening) {
      _sendFailed(id, 'worker is not open', FailureKind.notOpen);
      return;
    }
    if (id <= 0) {
      _sendFailed(id, 'generation id must be positive', FailureKind.invalidId);
      return;
    }
    if (id <= _highestStartedId) {
      final bool duplicate = id == _activeId;
      _sendFailed(
        id,
        duplicate ? 'duplicate generation id' : 'stale generation id',
        duplicate ? FailureKind.duplicate : FailureKind.stale,
      );
      return;
    }
    if (_state == _State.running) {
      _sendFailed(id, 'busy: another generation is active', FailureKind.busy);
      return;
    }

    // The backend performs any join needed to reuse its thread inside start().
    // It reports the join explicitly so Reaped is never emitted on an
    // assumption. A backend throw proves neither a join nor a start.
    final bool joinPending = _hasPendingJoin;
    _StartResult result;
    try {
      result = _backend.start(request, joinPending: joinPending);
    } on Object catch (error) {
      _sendFailed(
        id,
        'backend failed to start: $error',
        FailureKind.backendStart,
      );
      return;
    }

    if (joinPending && result.previousJoined) {
      _emitReapedIfPending();
    }

    // Join invariant: a backend may not accept a new generation while a
    // previous thread is still pending unless it proved the join. Accepting it
    // would silently drop the pending join ownership.
    if (joinPending && result.started && !result.previousJoined) {
      _lifecycleFault =
          'backend started a generation without joining the previous thread';
      // The backend accepted a generation that this worker is refusing to own.
      // Ask it to stop immediately so the fault does not leave an untracked
      // generation running until close. A cancellation failure is reported as
      // CancelFailed; the lifecycle fault is already recorded either way.
      _safeCancel(id, 'lifecycle fault');
      _sendFailed(
        id,
        'backend lifecycle violation: $_lifecycleFault',
        FailureKind.backendStart,
      );
      return;
    }

    if (!result.started) {
      _sendFailed(
        id,
        'backend failed to start: ${result.reason ?? 'rejected'}',
        FailureKind.backendStart,
      );
      return;
    }

    // The high-water mark and active id move only after the backend accepted
    // the generation. A failed start leaves its id retryable.
    _highestStartedId = id;
    _activeId = id;
    _pollTicks = 0;
    _state = _State.running;

    // Fresh ack/credit window for this generation.
    _nextBatchSeq = 0;
    _ackedSeq = 0;
    _cancelRequested = false;
    _pendingPoll = null;

    _events.send(Started(id));
    _pollTimer = Timer.periodic(_bootstrap.pollInterval, _onTick);
  }

  void _onAck(AckTokens request) {
    if (request.id != _activeId || _state != _State.running) {
      // Acks for a completed or dropped generation never affect a newer one.
      return;
    }
    if (request.seq <= _ackedSeq || request.seq > _nextBatchSeq) {
      return; // Duplicate or impossible acknowledgement.
    }
    _ackedSeq = request.seq;
  }

  void _onCancel(CancelRequest request) {
    final int id = request.id;

    if (id == _activeId && _state == _State.running) {
      // Only treat the generation as stopping when the backend actually
      // accepted the stop. A failed cancellation means the generation keeps
      // running and must keep delivering its tokens.
      if (_safeCancel(id, 'stop')) {
        _cancelRequested = true;
        _events.send(Cancelled(id, started: true, reason: null));
      }
      return;
    }
    if (id == _lastCompletedId) {
      _events.send(Cancelled(
        id,
        started: false,
        reason: 'generation already completed',
      ));
      return;
    }
    _events.send(Cancelled(
      id,
      started: false,
      reason: 'unknown or stale generation id',
    ));
  }

  void _onClose() {
    if (_closing) {
      return;
    }
    _closing = true;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;

    if (_state == _State.opening) {
      // The backend open never completed, so no handle is available yet.
      // Settle the pending open, then close the worker.
      _openTimer?.cancel();
      _openTimer = null;
      _state = _State.unopened;
      _events.send(const OpenFailed('worker closed before open completed'));
      _finishClose();
      return;
    }

    if (_state != _State.running) {
      _finishClose();
      return;
    }

    // Ask the backend to stop, but keep draining until it reports completion.
    // A cancellation failure is reported explicitly and never turns into a
    // successful stop or an unrelated Failed event.
    _safeCancel(_activeId, 'close');
    _closeTimer = Timer(_bootstrap.closeTimeout, () {
      if (_state != _State.running || _closeTimedOut) {
        return;
      }
      _closeTimedOut = true;
      _events.send(const CloseTimeout(
        'generation is still running; the handle will be released after it '
        'completes',
      ));

      // Test-only: reproduce a worker that acknowledges the timeout and then
      // blocks inside synchronous native work forever.
      if (_bootstrap.blockAfterCloseTimeout) {
        _enterGate('close-timeout');
      }
    });
  }

  // ---------------------------------------------------------------------------
  // Polling
  // ---------------------------------------------------------------------------

  void _onTick(Timer timer) {
    if (_state != _State.running) {
      timer.cancel();
      return;
    }

    // Backpressure: stop polling while the consumer owes acknowledgements.
    // Cancellation and close bypass the window so a paused consumer can never
    // deadlock the shutdown path; no tokens are sent in those states.
    final bool shuttingDown = _closing || _cancelRequested;
    if (!shuttingDown && _outstandingBatches >= _maxOutstandingBatches) {
      return;
    }

    if (++_pollTicks > _bootstrap.maxPollTicks) {
      // Bounded failure path: never poll forever. Stage 1's fake backend always
      // stops, so this only guards against a broken backend.
      _safeCancel(_activeId, 'poll limit');
      _complete(workerErrorUnknown);
      return;
    }

    final StringBuffer buffer = StringBuffer();
    int produced = 0;
    int bytes = 0;
    bool completed = false;
    bool pollFailed = false;
    int errorCode = workerSuccess;

    try {
      while (produced < _bootstrap.maxTokensPerBatch) {
        final _PollResult result;
        final _PollResult? pending = _pendingPoll;
        if (pending != null) {
          _pendingPoll = null;
          result = pending;
        } else {
          result = _backend.poll();
        }

        final String? text = result.text;
        if (text == null) {
          if (result.completed) {
            completed = true;
            errorCode = result.errorCode;
          }
          break; // Nothing ready yet.
        }

        // Measure the real UTF-8 payload, not UTF-16 code units. One token that
        // alone exceeds the budget is still delivered intact; tokens are never
        // split.
        final int tokenBytes = utf8.encode(text).length;
        if (produced > 0 && bytes + tokenBytes > _bootstrap.maxBatchBytes) {
          _pendingPoll = result;
          break;
        }

        buffer.write(text);
        produced += result.tokenCount;
        bytes += tokenBytes;

        if (result.completed) {
          completed = true;
          errorCode = result.errorCode;
          break;
        }
      }
    } on Object {
      // The backend may still own a live thread. Do not release or claim a
      // reap here; keep ownership until a later start or close can join.
      pollFailed = true;
    }

    // Tokens always precede the completion event for the same generation, even
    // when the failing poll produced a partial batch first. Tokens produced
    // while a stop or close is draining are still delivered: the consumer owns
    // them and a failed cancellation must not lose output.
    if (buffer.isNotEmpty) {
      final int seq = ++_nextBatchSeq;
      _events.send(Tokens(_activeId, buffer.toString(), seq));
    }
    if (completed) {
      _complete(errorCode);
      return;
    }
    if (pollFailed) {
      // Ask the backend to stop before deferring cleanup. Ownership is still
      // retained until a later start or close obtains a genuine join/release.
      _safeCancel(_activeId, 'poll failure');
      _complete(workerErrorUnknown);
    }
  }

  /// Publishes completion. Never claims the backend has been reaped.
  void _complete(int errorCode) {
    _pollTimer?.cancel();
    _pollTimer = null;

    final int id = _activeId;
    _activeId = 0;
    _lastCompletedId = id;
    _lastReaped = false;
    _state = _State.idle;

    _events.send(Completed(id: id, errorCode: errorCode));

    if (_closing) {
      _finishClose();
    }
  }

  /// Whether a completed generation still needs a genuine join.
  bool get _hasPendingJoin => _lastCompletedId != 0 && !_lastReaped;

  /// Reports a reap only when a backend operation proved that a join returned.
  void _emitReapedIfPending() {
    if (!_hasPendingJoin) {
      return;
    }
    _lastReaped = true;
    _events.send(Reaped(_lastCompletedId));
  }

  void _finishClose() {
    if (_closeFinished) {
      return;
    }
    _closeFinished = true;

    _closeTimer?.cancel();
    _closeTimer = null;
    _handshakeTimer?.cancel();
    _handshakeTimer = null;
    _openTimer?.cancel();
    _openTimer = null;

    // Release performs the join and the resource release together. The result
    // must distinguish a successful join from an unproven one: nothing may be
    // released while the backend thread can still use it.
    final bool joinPending = _hasPendingJoin;
    _CloseResult result;
    try {
      result = _backend.release(joinPending: joinPending);
    } on Object catch (error) {
      // A throw proves nothing about the handle, so ownership is unproven.
      result = _CloseResult(
        error: 'release threw: $error',
        disposition: _ReleaseDisposition.unknown,
      );
    }

    // A lifecycle fault means the backend accepted a newer generation without
    // proving the join of the previous one. The join that close performs may
    // belong to a different generation, so its identity is unprovable: never
    // invent a Reaped event for an older id. Report cleanup failure instead,
    // even when the release itself succeeds.
    if (_lifecycleFault != null) {
      _state = _State.closed;
      _events.send(CleanupFailed(
        'backend lifecycle fault; generation identity is unprovable: '
        '$_lifecycleFault',
      ));
      _awaitCloseAck();
      return;
    }

    // The join truth is preserved even when the later release step failed.
    if (joinPending && result.previousJoined) {
      _emitReapedIfPending();
    }

    if (result.error != null || !result.isConfirmedRelease) {
      _state = _State.closed;
      _events.send(CleanupFailed(
        'backend cleanup failed: '
        '${result.error ?? result.disposition.name}',
      ));
      _awaitCloseAck();
      return;
    }
    if (joinPending && !result.previousJoined) {
      _state = _State.closed;
      _events.send(const CleanupFailed(
        'backend did not confirm that the previous thread was joined',
      ));
      _awaitCloseAck();
      return;
    }

    _state = _State.closed;
    _events.send(const Closed());
    _awaitCloseAck();
  }

  /// Keeps the worker isolate alive until the client has observed the terminal
  /// event. The client replies with [CloseAck]; only then is the inbox closed
  /// and the isolate allowed to exit. This removes the race between a queued
  /// terminal event and the isolate exit notification.
  void _awaitCloseAck() {
    _closeAckPending = true;
  }

  /// Asks the backend to cancel and never lets a backend exception escape.
  ///
  /// Returns `false` after reporting [CancelFailed]. The caller must not claim
  /// that the stop succeeded, and ownership stays with the backend until a
  /// genuine completion, join or release.
  bool _safeCancel(int id, String context) {
    try {
      _backend.cancel();
      return true;
    } on Object catch (error) {
      _events.send(CancelFailed(
          id,
          'backend cancel failed during $context: '
          '$error'));
      return false;
    }
  }

  /// Signals a blocking test gate, then blocks without burning a CPU core.
  ///
  /// This is test-only and only reachable when a fake gate is configured.
  void _enterGate(String label) {
    _bootstrap.fakeBackend?.gatePort?.send(label);
    // Sleep in short slices so the isolate can still be killed by the test and
    // the process does not spin. The isolate is deliberately blocked.
    while (true) {
      sleep(const Duration(milliseconds: 20));
    }
  }

  void _sendFailed(int id, String reason, FailureKind kind) {
    _events.send(Failed(id: id, reason: reason, kind: kind));
  }
}

// -----------------------------------------------------------------------------
// Backend
// -----------------------------------------------------------------------------

class _PollResult {
  const _PollResult({
    this.text,
    this.tokenCount = 0,
    this.completed = false,
    this.errorCode = workerSuccess,
  });

  final String? text;
  final int tokenCount;
  final bool completed;
  final int errorCode;
}

/// Result of a backend start attempt.
///
/// [previousJoined] is true only when the implementation actually completed a
/// pending join during this call. It must never be guessed.
final class _StartResult {
  const _StartResult.started({this.previousJoined = false})
      : started = true,
        reason = null;

  const _StartResult.rejected(this.reason, {this.previousJoined = false})
      : started = false;

  /// Whether a generation was accepted.
  final bool started;

  /// Whether a pending previous thread was genuinely joined.
  final bool previousJoined;

  /// Why the start was rejected, when [started] is false.
  final String? reason;
}

/// What a backend release attempt did with its handle.
///
/// This mirrors the native `LlamafuReleaseState` without guessing: a backend
/// may only report [released] or [alreadyReleased] when the native side proved
/// that no further use is possible.
enum _ReleaseDisposition {
  /// No handle was supplied; nothing was owned.
  none,

  /// The handle was released by this call.
  released,

  /// An earlier call released the handle; this is an idempotent success.
  alreadyReleased,

  /// The caller still owns the handle and may retry the release.
  retained,

  /// Teardown started but did not complete. The handle is not reusable.
  consumed,

  /// Ownership could not be proven.
  unknown,
}

extension on _ReleaseDisposition {
  bool get isConfirmedRelease =>
      this == _ReleaseDisposition.none ||
      this == _ReleaseDisposition.released ||
      this == _ReleaseDisposition.alreadyReleased;
}

/// Result of a backend release attempt.
final class _CloseResult {
  const _CloseResult({
    this.previousJoined = false,
    this.error,
    required this.disposition,
  });

  /// Whether a pending previous thread was genuinely joined.
  final bool previousJoined;

  /// Why cleanup failed, or null when it succeeded.
  final String? error;

  /// What happened to the handle.
  final _ReleaseDisposition disposition;

  /// Whether the backend proved that the handle is fully released.
  bool get isConfirmedRelease => disposition.isConfirmedRelease;
}

/// Backend operations the worker drives.
///
/// The backend owns any native thread. It must report joins explicitly rather
/// than relying on the worker to assume one happened:
///
/// * `start` performs any join needed to reuse the backend and reports whether
///   that join completed.
/// * `release` performs the final join and resource release, and reports
///   whether the pending join completed.
///
/// Native Stage 2 mapping (`llamafu_complete_stream_ex`):
///
/// * `error == SUCCESS` and `started == true` — a generation was accepted.
/// * `previous_joined == true` — a pending join returned; `Reaped` is truthful
///   even when `started == false` or `error != SUCCESS`.
/// * `join_attempted && !previous_joined` — the join failed or was impossible;
///   report no reap and no successful transition.
/// * `pre_join_error == true` — the failure happened before any join attempt.
///
/// Native release mapping (`llamafu_free_checked_ex`):
///
/// * `LLAMAFU_RELEASE_RELEASED` — the thread was joined and every resource was
///   released. `previous_joined` carries the join truth.
/// * `LLAMAFU_RELEASE_ALREADY_RELEASED` — an earlier call already released the
///   handle; this is an idempotent success.
/// * `LLAMAFU_RELEASE_RETAINED` — the caller still owns the handle and may
///   retry. The status error explains why the release did not complete.
/// * `LLAMAFU_RELEASE_DESTROYING` — teardown started but failed. The handle is
///   not reusable and must not be retried. `previous_joined` is still truthful.
/// * `LLAMAFU_RELEASE_UNKNOWN` — ownership could not be proven.
/// * `LLAMAFU_RELEASE_NONE` — no handle was supplied; nothing was owned.
///
/// A clean [Closed] requires a confirmed release. Retained, consumed or unknown
/// results produce [CleanupFailed] instead.
///
/// If an implementation cannot prove a join, it must report `false`; the worker
/// then emits [CleanupFailed] instead of [Reaped] or [Closed].
abstract class _Backend {
  /// Loads the backend and takes ownership of its handle.
  ///
  /// On throw, the backend must either leave no resources allocated or retain
  /// the partial handle. The worker always calls [release] before retrying, so
  /// a retained partial handle must be releasable.
  void open(OpenRequest request);

  /// Joins any pending previous thread and starts one generation.
  ///
  /// [joinPending] is true when the worker observed a completed generation that
  /// has not been reaped. Implementations must not report `previousJoined`
  /// unless a join actually returned. If a join succeeds but the new start is
  /// rejected, return a rejection with `previousJoined: true`.
  ///
  /// Implementations should report failure by returning a rejection rather than
  /// throwing. If they throw, the worker treats both the join and the start as
  /// unproven.
  _StartResult start(StartRequest request, {required bool joinPending});

  /// Requests cancellation without waiting for the backend thread.
  void cancel();

  /// Polls for the next token.
  _PollResult poll();

  /// Joins any pending previous thread and releases backend-owned resources.
  ///
  /// [joinPending] has the same meaning as in [start]. The returned
  /// `previousJoined` must be true only when that join returned successfully.
  /// `error` must be non-null when the join or release could not be completed.
  ///
  /// The disposition must be a confirmed release
  /// ([_ReleaseDisposition.released] or [_ReleaseDisposition.alreadyReleased])
  /// only when the backend proved that the handle can never be used again. A
  /// retained handle must be reported as [_ReleaseDisposition.retained]; a
  /// partially destroyed handle must be reported as
  /// [_ReleaseDisposition.consumed].
  ///
  /// Must tolerate being called with no open handle, after a failed open, and
  /// more than once.
  _CloseResult release({required bool joinPending});
}

/// Deterministic in-process model used by the Stage 1 tests.
///
/// This owns no native handle, thread or allocation. Its `previousJoined`
/// results are protocol simulations that exercise [Reaped] and [CleanupFailed];
/// they are not proof that a native thread was joined.
class _FakeBackend implements _Backend {
  _FakeBackend(this._config)
      : _remainingOpenFailures = _config.failOpens,
        _remainingOpenAfterAllocationFailures =
            _config.failOpensAfterAllocation,
        _remainingStartFailures = _config.failStarts,
        _remainingJoinFailures = _config.failJoins,
        _remainingCancelFailures = _config.failCancels;

  final FakeBackendConfig _config;

  int _remainingOpenFailures;
  int _remainingOpenAfterAllocationFailures;
  int _remainingStartFailures;
  int _remainingJoinFailures;
  int _remainingCancelFailures;

  int _next = 0;
  int _limit = 0;
  int _pollIndex = 0;
  int _startsCompleted = 0;
  bool _running = false;
  bool _cancelled = false;
  bool _threw = false;
  bool _opened = false;
  bool _partialOpen = false;
  bool _pollFailureObserved = false;
  bool _cancelAfterPollFailure = false;

  @override
  void open(OpenRequest request) {
    if (_config.blockOpen) {
      _blockForever('open');
    }
    if (_partialOpen) {
      throw StateError('partial open was not released before retry');
    }
    if (_remainingOpenAfterAllocationFailures > 0) {
      _remainingOpenAfterAllocationFailures--;
      _partialOpen = true;
      throw StateError('fake open failure after allocation');
    }
    if (_remainingOpenFailures > 0) {
      _remainingOpenFailures--;
      throw StateError('fake open failure');
    }
    _opened = true;
  }

  @override
  _StartResult start(StartRequest request, {required bool joinPending}) {
    final int? blockAfter = _config.blockStartAfter;
    if (blockAfter != null && _startsCompleted >= blockAfter) {
      _blockForever('start');
    }
    if (_partialOpen) {
      throw StateError('partial open was not released before start');
    }
    if (_config.requireCancelAfterPollFailure &&
        _pollFailureObserved &&
        !_cancelAfterPollFailure) {
      return const _StartResult.rejected(
        'poll failure was not cancelled before joining',
      );
    }

    bool joined = false;
    if (joinPending) {
      if (_remainingJoinFailures > 0) {
        _remainingJoinFailures--;
        return const _StartResult.rejected('fake join failure');
      }
      joined = true;
      _pollFailureObserved = false;
      _cancelAfterPollFailure = false;
    }

    final int? failAfterStarts = _config.failStartsAfter;
    final bool startFailureActive =
        failAfterStarts == null || _startsCompleted >= failAfterStarts;
    if (startFailureActive && _remainingStartFailures > 0) {
      _remainingStartFailures--;
      // No generation accepted. A join that already returned is still
      // reported so the worker can emit Reaped before Failed.
      return _StartResult.rejected(
        'fake start failure',
        previousJoined: joined,
      );
    }

    _next = 0;
    _pollIndex = 0;
    _limit = request.maxTokens < _config.tokenCount
        ? request.maxTokens
        : _config.tokenCount;
    _running = true;
    _cancelled = false;
    _startsCompleted++;
    // `startWithoutJoin` deliberately violates the join invariant so the worker
    // can be tested against a non-conforming backend.
    return _StartResult.started(
      previousJoined: joined && !_config.startWithoutJoin,
    );
  }

  @override
  void cancel() {
    if (_remainingCancelFailures > 0) {
      _remainingCancelFailures--;
      throw StateError('fake cancellation failure');
    }
    if (_config.requireCancelAfterPollFailure && _pollFailureObserved) {
      _cancelAfterPollFailure = true;
    }
    if (_config.honourCancel) {
      _cancelled = true;
    }
  }

  @override
  _PollResult poll() {
    final int? throwAt = _config.throwAtPoll;
    if (throwAt != null && !_threw && _pollIndex >= throwAt) {
      _threw = true;
      _pollFailureObserved = true;
      throw StateError('fake poll failure');
    }
    _pollIndex++;

    if (!_running) {
      return const _PollResult(completed: true);
    }
    if (_cancelled) {
      _running = false;
      return const _PollResult(completed: true, errorCode: workerAborted);
    }

    final int? overflowAt = _config.queueOverflowAtToken;
    if (overflowAt != null && _next >= overflowAt) {
      _running = false;
      return const _PollResult(completed: true, errorCode: workerQueueFull);
    }

    final int? errorAt = _config.errorAtToken;
    if (errorAt != null && _next >= errorAt) {
      _running = false;
      return _PollResult(completed: true, errorCode: _config.errorCode);
    }
    if (_next >= _limit) {
      _running = false;
      return const _PollResult(completed: true);
    }

    final StringBuffer buffer = StringBuffer();
    int produced = 0;
    for (int i = 0; i < _config.tokensPerTick && _next < _limit; i++) {
      buffer.write('${_config.tokenPrefix}$_next ');
      _next++;
      produced++;
      if (errorAt != null && _next >= errorAt) {
        break;
      }
    }

    if (buffer.isEmpty) {
      _running = false;
      return const _PollResult(completed: true);
    }
    return _PollResult(text: buffer.toString(), tokenCount: produced);
  }

  @override
  _CloseResult release({required bool joinPending}) {
    if (_config.blockRelease) {
      _blockForever('release');
    }

    if (!_opened && !_partialOpen && !joinPending) {
      // No handle was ever opened and no join is pending.
      return const _CloseResult(disposition: _ReleaseDisposition.none);
    }

    bool joined = false;
    if (joinPending) {
      if (_config.requireCancelAfterPollFailure &&
          _pollFailureObserved &&
          !_cancelAfterPollFailure) {
        return const _CloseResult(
          error: 'poll failure was not cancelled before joining',
          disposition: _ReleaseDisposition.retained,
        );
      }
      if (_remainingJoinFailures > 0) {
        _remainingJoinFailures--;
        // The handle is retained and a later release may retry the join.
        return const _CloseResult(
          error: 'fake join failure',
          disposition: _ReleaseDisposition.retained,
        );
      }
      joined = true;
    }

    if (_config.failRelease) {
      // The join (if any) already returned, so the join truth is preserved even
      // though teardown did not complete.
      return _CloseResult(
        previousJoined: joined,
        error: 'fake release failure',
        disposition: _ReleaseDisposition.consumed,
      );
    }

    _opened = false;
    _partialOpen = false;
    // Protocol simulation only: the fake owns no resource to release.
    return _CloseResult(
      previousJoined: joined,
      disposition: _ReleaseDisposition.released,
    );
  }

  /// Blocks the isolate deliberately, signalling a test gate first.
  ///
  /// Sleeping in slices keeps the CPU idle and still lets the test kill the
  /// isolate. This is test-only.
  void _blockForever(String label) {
    _config.gatePort?.send(label);
    while (true) {
      sleep(const Duration(milliseconds: 20));
    }
  }
}
