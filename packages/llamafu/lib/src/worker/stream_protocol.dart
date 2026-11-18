import 'dart:isolate';

/// A generation completed normally.
const int workerSuccess = 0;

/// A generation stopped because cancellation was requested.
///
/// Native Stage 2 note: `llamafu_read_stream_token` returns
/// `LLAMAFU_ERROR_ABORTED` for a normal completion once the token queue has
/// been drained. A native adapter must map that result to [workerSuccess]
/// unless cancellation was actually requested, so the UI can distinguish a
/// natural end from the user pressing Stop.
const int workerAborted = -36;

/// A generation failed for a reason the worker could not classify.
const int workerErrorUnknown = -1;

/// The previous worker thread could not be joined.
///
/// Mirrors `LLAMAFU_ERROR_JOIN_FAILED`. Distinct from a malformed request.
const int workerJoinFailed = -40;

/// A new generation was refused because undrained tokens remain.
const int workerStreamNotDrained = -41;

/// The bounded native token queue overflowed.
///
/// The generation stops with this code; already-queued tokens are still
/// delivered before the error.
const int workerQueueFull = -42;

/// Hard upper bound on the ack/credit window accepted by [WorkerBootstrap].
///
/// The worker clamps any configured value to this range so a caller cannot
/// disable backpressure by passing an arbitrarily large window.
const int maxOutstandingBatchesLimit = 8;

/// Default number of unacknowledged batches the worker may have in flight.
///
/// Four batches of at most 32 tokens and 8192 bytes keeps client-side buffering
/// at roughly 128 tokens / 32 KiB while still allowing useful batching.
const int defaultMaxOutstandingBatches = 4;

/// Classification of a rejected generation request.
///
/// A [Failed] event always means that no generation was accepted. The worker
/// only advances its highest accepted id after the backend start succeeds.
enum FailureKind {
  /// Another generation is already running.
  busy,

  /// The id is currently active or was already accepted.
  duplicate,

  /// The id is lower than the highest accepted id.
  stale,

  /// The id is not positive.
  invalidId,

  /// The worker has not finished opening.
  notOpen,

  /// The worker is shutting down.
  closing,

  /// The backend rejected the start before accepting a generation.
  backendStart,
}

/// Requests sent from the UI isolate to the worker isolate.
sealed class WorkerRequest {
  const WorkerRequest();
}

/// Loads the model and takes ownership of the native handle.
final class OpenRequest extends WorkerRequest {
  /// Creates an open request for [modelPath].
  const OpenRequest({
    required this.modelPath,
    this.threads = 4,
    this.contextSize = 512,
  });

  /// Absolute path of the model file.
  final String modelPath;

  /// Number of inference threads.
  final int threads;

  /// Context window size.
  final int contextSize;
}

/// Starts one generation.
///
/// The id is created by the UI isolate and must increase with every accepted
/// generation for the lifetime of the client. An id is consumed only when the
/// backend start succeeds; a [Failed] request leaves the id retryable because
/// no generation was accepted.
final class StartRequest extends WorkerRequest {
  /// Creates a start request for generation [id].
  const StartRequest({
    required this.id,
    required this.prompt,
    this.maxTokens = 256,
    this.temperature = 0.8,
  });

  /// UI-created, monotonically increasing generation id.
  final int id;

  /// Prompt passed to the model.
  final String prompt;

  /// Upper bound on generated tokens.
  final int maxTokens;

  /// Sampling temperature.
  final double temperature;
}

/// Requests cancellation of [id].
///
/// Cancellation never waits for the worker and never joins the backend.
final class CancelRequest extends WorkerRequest {
  /// Creates a cancellation request for generation [id].
  const CancelRequest(this.id);

  /// Generation to cancel.
  final int id;
}

/// Asks the worker to stop, drain, join and release the backend.
final class CloseRequest extends WorkerRequest {
  /// Creates a close request.
  const CloseRequest();
}

/// Acknowledges delivery of batch [seq] for generation [id].
///
/// The worker may keep at most `maxOutstandingBatches` unacknowledged batches
/// in flight. An ack releases one slot, so the worker resumes polling.
final class AckTokens extends WorkerRequest {
  /// Creates an acknowledgement for one delivered batch.
  const AckTokens(this.id, this.seq);

  /// Generation the batch belonged to.
  final int id;

  /// Batch sequence that was delivered to the consumer.
  final int seq;
}

/// Acknowledges a terminal event so the worker may let its isolate exit.
///
/// The worker keeps its inbox open after sending [Closed] or [CleanupFailed]
/// until this arrives. That makes the terminal event ordering deterministic:
/// the isolate cannot exit before the client has observed the result.
final class CloseAck extends WorkerRequest {
  /// Creates a close acknowledgement.
  const CloseAck();
}

/// Events sent from the worker isolate to the UI isolate.
sealed class WorkerEvent {
  const WorkerEvent();
}

/// The first event on the event port.
final class Ready extends WorkerEvent {
  /// Creates the handshake event carrying the request port.
  const Ready(this.requests);

  /// Port the client must use for [WorkerRequest]s.
  final SendPort requests;
}

/// The worker has begun loading the handle.
///
/// Emitted before every open attempt, including an immediate one. Test
/// synchronization: this event lets a test wait for the exact opening state
/// instead of guessing a delay. [Opened] or [OpenFailed] always follows unless
/// the worker is closed or terminated first.
final class Opening extends WorkerEvent {
  /// Creates an opening event.
  const Opening();
}

/// The handle is loaded and the worker accepts generations.
final class Opened extends WorkerEvent {
  /// Creates an opened event.
  const Opened();
}

/// The handle could not be loaded.
final class OpenFailed extends WorkerEvent {
  /// Creates a failed-open event with a human-readable [message].
  const OpenFailed(this.message);

  /// Reason the handle could not be loaded.
  final String message;
}

/// Generation [id] was accepted and the backend is producing tokens.
///
/// Receipt of this event is the only proof that the id was consumed. A request
/// that only reached the port, or whose backend start failed, does not consume
/// the id.
final class Started extends WorkerEvent {
  /// Creates a started event for [id].
  const Started(this.id);

  /// Generation that started.
  final int id;
}

/// A bounded batch of generated text for [id].
///
/// Batches are limited by the worker configuration so token delivery never
/// floods the event port. Token order is preserved across batches. [seq] is a
/// per-generation batch sequence starting at 1. Every batch must be
/// acknowledged with [AckTokens] before it stops counting against the worker's
/// outstanding-batch window.
final class Tokens extends WorkerEvent {
  /// Creates a token batch for [id].
  const Tokens(this.id, this.text, this.seq);

  /// Generation the batch belongs to.
  final int id;

  /// Concatenated text produced by this batch.
  final String text;

  /// Per-generation batch sequence, starting at 1.
  final int seq;
}

/// Generation [id] finished and every token has already been sent in order.
///
/// [reaped] is always `false`. Completion is not reaping: the backend thread
/// may still be finishing. A separate [Reaped] event is emitted after a join
/// has actually returned.
///
/// No [Tokens] event for [id] may follow this event.
final class Completed extends WorkerEvent {
  /// Creates a completion event for [id].
  const Completed({required this.id, required this.errorCode});

  /// Generation that completed.
  final int id;

  /// [workerSuccess], [workerAborted] or a failure code.
  final int errorCode;

  /// Always `false`: see the class documentation.
  bool get reaped => false;
}

/// The backend thread for [id] has actually been joined.
///
/// This is the only event that may report a reaped generation. The worker emits
/// it only when a backend operation explicitly reports that a pending join
/// returned successfully, never merely because completion was observed and
/// never merely because a request was sent.
///
/// Stage 1 simulation: the fake backend has no thread. Its join result is a
/// protocol simulation used to exercise this event. It is not evidence that a
/// native thread was joined.
///
/// Native Stage 2 contract: `llamafu_complete_stream_ex` and
/// `llamafu_free_checked_ex` report the join result explicitly, including when
/// the new start is rejected after a successful join and when a later release
/// step fails. A native backend must report a join only when one of those
/// operations proves it returned, and must never report a join based on an
/// assumption.
final class Reaped extends WorkerEvent {
  /// Creates a reaped event for [id].
  const Reaped(this.id);

  /// Generation whose backend thread was joined.
  final int id;
}

/// A cancellation request was handled.
///
/// [started] is `true` when the generation was already running and the
/// backend was asked to stop. When it is `false`, [reason] explains why the
/// request had no effect. This event is informational: it never closes or
/// otherwise affects a newer generation.
final class Cancelled extends WorkerEvent {
  /// Creates a cancellation event for [id].
  const Cancelled(this.id, {required this.started, this.reason});

  /// Generation the request referred to.
  final int id;

  /// Whether the backend was asked to stop.
  final bool started;

  /// Why the request had no effect, when [started] is `false`.
  final String? reason;
}

/// The backend could not carry out a cancellation request.
///
/// The generation keeps running and the worker keeps ownership of the backend
/// resources. This is reported instead of a misleading [Failed] or a
/// [Cancelled] that claims the stop succeeded.
final class CancelFailed extends WorkerEvent {
  /// Creates a cancellation-failure event for [id].
  const CancelFailed(this.id, this.message);

  /// Generation the failed cancellation referred to, or `0` when it was not
  /// tied to a generation (for example during close).
  final int id;

  /// Explanation of the backend cancellation failure.
  final String message;
}

/// An unexpected worker-side fault that is not attributable to one generation.
///
/// Used instead of [Failed] so a request-handling fault can never be reported
/// against an unrelated generation id.
final class WorkerFault extends WorkerEvent {
  /// Creates a fault event with a human-readable [message].
  const WorkerFault(this.message);

  /// Explanation of the fault.
  final String message;
}

/// A request was rejected and no generation was started.
///
/// [kind] classifies the rejection. Because no generation was accepted, the
/// same id remains retryable unless it was already started by an earlier
/// accepted request.
final class Failed extends WorkerEvent {
  /// Creates a rejection event for [id].
  const Failed({
    required this.id,
    required this.reason,
    required this.kind,
  });

  /// Generation the rejected request referred to.
  final int id;

  /// Human-readable rejection reason.
  final String reason;

  /// Structured rejection category.
  final FailureKind kind;
}

/// The worker has stopped and its required cleanup operations completed.
///
/// Reaping and release are separate operations:
///
/// * [Reaped] reports a backend thread join.
/// * The backend's release hook reports that backend-owned resources were
///   released.
///
/// This event is emitted only after the backend reports that its pending join
/// returned and that its release hook succeeded. If a join cannot be proven, or
/// a cleanup operation throws, the worker emits [CleanupFailed] instead and
/// does not claim that cleanup completed.
///
/// The Stage 1 fake backend owns no native allocation, so its release hook is a
/// no-op; releasing a real native handle is a mandatory Stage 2 backend
/// responsibility.
final class Closed extends WorkerEvent {
  /// Creates a closed event.
  const Closed();
}

/// A required cleanup operation failed while the worker was closing.
///
/// The worker stopped processing requests but could not prove that the backend
/// thread was joined or that backend resources were released. It therefore
/// reports failure rather than pretending cleanup is safe. The handle may
/// remain owned until the process exits; Stage 2 must treat this as a leak and
/// surface it to the caller.
final class CleanupFailed extends WorkerEvent {
  /// Creates a cleanup-failure event with a human-readable [message].
  const CleanupFailed(this.message);

  /// Explanation of the failed cleanup operation.
  final String message;
}

/// The close request could not stop the generation before the close timeout.
///
/// The worker keeps draining and still emits [Completed] and then [Closed] (or
/// [CleanupFailed]); nothing is released before the backend has finished using
/// it.
final class CloseTimeout extends WorkerEvent {
  /// Creates a close-timeout event with a human-readable [message].
  const CloseTimeout(this.message);

  /// Explanation of the timeout.
  final String message;
}

/// Spawn payload for the worker isolate.
final class WorkerBootstrap {
  /// Creates the bootstrap description for one worker.
  const WorkerBootstrap({
    required this.events,
    this.pollInterval = const Duration(milliseconds: 8),
    this.maxTokensPerBatch = 32,
    this.maxBatchBytes = 8192,
    this.maxOutstandingBatches = defaultMaxOutstandingBatches,
    this.closeTimeout = const Duration(seconds: 2),
    this.maxPollTicks = 100000,
    this.handshakeDelay = Duration.zero,
    this.openDelay = Duration.zero,
    this.crashAfter,
    this.blockAfterCloseTimeout = false,
    this.fakeBackend,
  });

  /// Port used by the worker to publish [WorkerEvent]s.
  final SendPort events;

  /// Poll cadence.
  ///
  /// The worker polls with a timer, so every tick yields to the isolate event
  /// loop and control messages stay processable.
  final Duration pollInterval;

  /// Upper bound on tokens joined into one [Tokens] event.
  final int maxTokensPerBatch;

  /// Upper bound on the UTF-8 encoded byte length joined into one [Tokens]
  /// event. A single token that alone exceeds this bound is still delivered
  /// intact, because tokens are never split.
  final int maxBatchBytes;

  /// Number of unacknowledged [Tokens] batches the worker may have in flight.
  ///
  /// A value outside 1..[maxOutstandingBatchesLimit] is clamped by the worker,
  /// so callers cannot disable backpressure with a huge window.
  final int maxOutstandingBatches;

  /// How long a [CloseRequest] waits for an in-flight generation to stop.
  final Duration closeTimeout;

  /// Hard stop for a backend that never reports completion.
  final int maxPollTicks;

  /// Stage 1 test synchronization only: delays the [Ready] handshake.
  ///
  /// Production always uses the zero default.
  final Duration handshakeDelay;

  /// Stage 1 test synchronization only: delays the backend open.
  ///
  /// The worker emits [Opening] before every open attempt. When this delay is
  /// non-zero it stays in the opening state until the delay elapses.
  /// Production always uses the zero default.
  final Duration openDelay;

  /// Stage 1 test synchronization only: raises an uncaught isolate error after
  /// this delay.
  ///
  /// Used to exercise the real isolate error listener instead of only
  /// [Isolate.kill]. Production always uses the null default.
  final Duration? crashAfter;

  /// Test only: after the worker emits [CloseTimeout] it blocks forever inside
  /// synchronous work, exactly like a native call that ignores cancellation.
  ///
  /// This reproduces the audit's "inner CloseTimeout followed by a hang" case
  /// deterministically. The test must kill the isolate afterwards. Production
  /// always uses the `false` default.
  final bool blockAfterCloseTimeout;

  /// Stage 1 only. When null the worker uses a default fake backend.
  final FakeBackendConfig? fakeBackend;
}

/// Stage 1 fake backend configuration.
///
/// This is **test-only**. It is never used by production inference and exists
/// so the worker foundation can be exercised without Android, llama.cpp or
/// FFI. The fake owns no native handle, thread or allocation.
final class FakeBackendConfig {
  /// Creates a fake backend description.
  const FakeBackendConfig({
    this.tokenCount = 8,
    this.tokensPerTick = 2,
    this.errorAtToken,
    this.errorCode = workerErrorUnknown,
    this.queueOverflowAtToken,
    this.honourCancel = true,
    this.tokenPrefix = 't',
    this.failOpens = 0,
    this.failOpensAfterAllocation = 0,
    this.failStarts = 0,
    this.failStartsAfter,
    this.failJoins = 0,
    this.throwAtPoll,
    this.failRelease = false,
    this.blockOpen = false,
    this.blockStartAfter,
    this.blockRelease = false,
    this.requireCancelAfterPollFailure = false,
    this.failCancels = 0,
    this.startWithoutJoin = false,
    this.gatePort,
  });

  /// Total number of tokens produced by one generation.
  final int tokenCount;

  /// Tokens produced by a single poll.
  final int tokensPerTick;

  /// Emits [errorCode] instead of the token at this index.
  ///
  /// When null the generation completes successfully.
  final int? errorAtToken;

  /// Code reported when [errorAtToken] is reached.
  final int errorCode;

  /// Simulates the bounded native queue reaching its limit at this token index.
  ///
  /// The poll completes with [workerQueueFull] and no text, exactly like a
  /// native worker that stopped generating on queue overflow. Tokens produced
  /// earlier are still delivered.
  final int? queueOverflowAtToken;

  /// When false, cancel requests are ignored so close timeout paths can be
  /// exercised.
  final bool honourCancel;

  /// Prefix of each token; tokens are emitted as `$tokenPrefix$index `.
  final String tokenPrefix;

  /// Number of initial `open` calls that throw before opening.
  final int failOpens;

  /// Number of initial `open` calls that allocate a partial handle, then throw.
  ///
  /// The fake refuses a later `open` until that partial handle is released, so
  /// a test can prove the worker cleans up before retrying.
  final int failOpensAfterAllocation;

  /// Number of initial `start` calls that throw before accepting a generation.
  ///
  /// A failed start must not consume the generation id.
  final int failStarts;

  /// Number of successful starts that must complete before [failStarts] takes
  /// effect.
  ///
  /// Lets a test fail a start that follows a completed generation, so the
  /// backend performs a genuine join and then rejects the new start.
  final int? failStartsAfter;

  /// Number of join attempts that fail before a join succeeds.
  ///
  /// Used to prove that a failed join never emits [Reaped] and that a later
  /// attempt can still reap exactly once.
  final int failJoins;

  /// Zero-based poll index at which one `poll` call throws, once.
  ///
  /// This simulates an FFI failure while the backend thread may still be live.
  final int? throwAtPoll;

  /// When true, the release hook throws so cleanup failure can be tested.
  final bool failRelease;

  /// Test only: blocks the worker isolate inside `open` forever.
  ///
  /// Used to exercise the client's outer close timeout while an open request is
  /// pending. The test must kill the isolate afterwards.
  final bool blockOpen;

  /// Test only: blocks the worker isolate inside `start` once at least this
  /// many starts have completed.
  ///
  /// A value of `1` allows the first start and blocks the second. Used to
  /// exercise the outer close timeout while a join/start is pending.
  final int? blockStartAfter;

  /// Test only: blocks the worker isolate inside `release` forever.
  ///
  /// Used to exercise the outer close timeout while a join/release is pending.
  final bool blockRelease;

  /// Test only: makes `start`/`release` fail if a poll failure was not followed
  /// by a `cancel` request.
  ///
  /// This proves the worker asks the backend to stop before deferring cleanup.
  final bool requireCancelAfterPollFailure;

  /// Number of initial `cancel` calls that throw.
  ///
  /// Used to prove that a backend cancellation exception is reported
  /// explicitly, cannot escape the worker handler, and does not corrupt
  /// generation state.
  final int failCancels;

  /// Test only: makes a `start` that follows a completed generation report
  /// `started: true` without reporting a join.
  ///
  /// This is an inconsistent backend response used to prove that the worker
  /// enforces the join invariant instead of silently losing the pending join.
  final bool startWithoutJoin;

  /// Test only: receives a gate label as soon as a blocking test gate is
  /// entered.
  ///
  /// Labels are `open`, `start`, `release`, `poll` and `close-timeout`. Tests
  /// must await the label before asserting timeout or close behavior so they
  /// never rely on FIFO ordering plus a delay.
  final SendPort? gatePort;
}
