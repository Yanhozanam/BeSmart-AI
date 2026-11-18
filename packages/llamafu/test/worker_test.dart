import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:llamafu/src/worker/stream_client.dart';
import 'package:llamafu/src/worker/stream_protocol.dart';
import 'package:test/test.dart';

const Duration _fastPoll = Duration(milliseconds: 2);

/// Waits for an event-loop turn when there is no observable event to await.
///
/// Used only after client abandonment, where the isolate exit listener has no
/// public event. Every other test waits for `Started`, `Tokens`, `Completed`,
/// `Reaped`, `Closed`, `CleanupFailed`, a client future, or a [_Gate] signal.
Future<void> _pump([int milliseconds = 20]) =>
    Future<void>.delayed(Duration(milliseconds: milliseconds));

/// Polls [predicate] until it is true or [timeout] elapses.
///
/// Used for bounds assertions where the exact event count is the observable,
/// not a fixed delay.
Future<void> _waitFor(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 5),
  String? reason,
}) async {
  final Stopwatch watch = Stopwatch()..start();
  while (!predicate()) {
    if (watch.elapsed > timeout) {
      throw TimeoutException(reason ?? 'condition not reached');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// Deterministic entry signal for the fake backend's blocking test gates.
final class _Gate {
  _Gate() {
    _port.listen((Object? message) {
      if (message is String) {
        _controller.add(message);
      }
    });
  }

  final ReceivePort _port = ReceivePort();
  final StreamController<String> _controller =
      StreamController<String>.broadcast();

  SendPort get sendPort => _port.sendPort;

  /// Completes when the named gate is entered.
  Future<void> expect(String label) => _controller.stream
      .firstWhere((String value) => value == label)
      .timeout(const Duration(seconds: 5));

  Future<void> close() async {
    _port.close();
    await _controller.close();
  }
}

Future<LlamafuStreamClient> _spawn({
  FakeBackendConfig? backend,
  Duration pollInterval = _fastPoll,
  Duration closeTimeout = const Duration(seconds: 2),
  Duration? outerCloseTimeout,
  int maxTokensPerBatch = 32,
  int maxBatchBytes = 8192,
  int maxOutstandingBatches = defaultMaxOutstandingBatches,
  Duration handshakeDelay = Duration.zero,
  Duration openDelay = Duration.zero,
  Duration? crashAfter,
  bool blockAfterCloseTimeout = false,
}) =>
    LlamafuStreamClient.spawn(
      pollInterval: pollInterval,
      closeTimeout: closeTimeout,
      outerCloseTimeout: outerCloseTimeout,
      maxTokensPerBatch: maxTokensPerBatch,
      maxBatchBytes: maxBatchBytes,
      maxOutstandingBatches: maxOutstandingBatches,
      handshakeDelay: handshakeDelay,
      openDelay: openDelay,
      crashAfter: crashAfter,
      blockAfterCloseTimeout: blockAfterCloseTimeout,
      fakeBackend: backend,
    );

Future<LlamafuStreamClient> _openClient({
  FakeBackendConfig? backend,
  Duration pollInterval = _fastPoll,
  Duration closeTimeout = const Duration(seconds: 2),
  int maxTokensPerBatch = 32,
  int maxBatchBytes = 8192,
  int maxOutstandingBatches = defaultMaxOutstandingBatches,
}) async {
  final LlamafuStreamClient client = await _spawn(
    backend: backend,
    pollInterval: pollInterval,
    closeTimeout: closeTimeout,
    maxTokensPerBatch: maxTokensPerBatch,
    maxBatchBytes: maxBatchBytes,
    maxOutstandingBatches: maxOutstandingBatches,
  );
  await client.open(modelPath: 'fake-model', threads: 1, contextSize: 128);
  addTearDown(() async {
    if (client.isClosed || client.isTerminated) {
      return;
    }
    final CloseStatus status = await client.close().timeout(
          const Duration(seconds: 10),
          onTimeout: () => CloseStatus.timedOut,
        );
    if (status != CloseStatus.closed && !client.isTerminated) {
      client.debugKill();
    }
  });
  return client;
}

String _expectedText(int count, {String prefix = 't'}) {
  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < count; i++) {
    buffer.write('$prefix$i ');
  }
  return buffer.toString();
}

void _expectNoTokensAfterCompletion(List<WorkerEvent> events) {
  final Set<int> completedIds = <int>{};
  for (final WorkerEvent event in events) {
    if (event is Completed) {
      completedIds.add(event.id);
    } else if (event is Tokens) {
      expect(
        completedIds.contains(event.id),
        isFalse,
        reason: 'token batch for ${event.id} arrived after Completed',
      );
    }
  }
}

/// Captures the error of [future] without leaving it unhandled.
Future<Object?> _errorOf<T>(Future<T> future) =>
    future.then<Object?>((T _) => null, onError: (Object error) => error);

void main() {
  test('worker starts, opens and closes cleanly', () async {
    final LlamafuStreamClient client = await _openClient();

    expect(client.isOpen, isTrue);
    expect(client.isClosed, isFalse);

    final CloseStatus status = await client.close();

    expect(status, CloseStatus.closed);
    expect(client.isClosed, isTrue);
    await client.done;
  });

  test('normal generation preserves order and completes exactly once',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 10, tokensPerTick: 3),
      maxTokensPerBatch: 4,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final Completer<Completed> completed = Completer<Completed>();
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen((WorkerEvent event) {
      events.add(event);
      if (event is Completed && !completed.isCompleted) {
        completed.complete(event);
      }
    });

    final String text = await client.generate(id: 1, prompt: 'hello').join();
    final Completed completion =
        await completed.future.timeout(const Duration(seconds: 5));

    expect(text, _expectedText(10));
    expect(completion.errorCode, workerSuccess);
    expect(completion.reaped, isFalse);

    final List<Tokens> tokenEvents = events.whereType<Tokens>().toList();
    expect(tokenEvents.length, greaterThan(1));
    expect(tokenEvents.every((Tokens event) => event.id == 1), isTrue);
    expect(events.first, isA<Started>());
    expect(events.last, isA<Completed>());
    expect(events.whereType<Reaped>(), isEmpty);
    _expectNoTokensAfterCompletion(events);

    await subscription.cancel();
  });

  test('user stop cancels the generation and reports an aborted completion',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 200, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 5),
      maxTokensPerBatch: 2,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final Completer<Completed> completed = Completer<Completed>();
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen((WorkerEvent event) {
      events.add(event);
      if (event is Completed && !completed.isCompleted) {
        completed.complete(event);
      }
    });

    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    final Future<Tokens> firstTokens = client.events
        .firstWhere((WorkerEvent event) => event is Tokens)
        .then((WorkerEvent event) => event as Tokens);
    client.generate(id: 1, prompt: 'p').listen(
          tokens.add,
          onDone: done.complete,
          onError: done.completeError,
        );

    await started.timeout(const Duration(seconds: 5));
    // Wait until tokens have actually flowed so the stop has partial output to
    // preserve, instead of guessing a delay.
    await firstTokens.timeout(const Duration(seconds: 5));
    client.cancel(1);

    final Completed completion =
        await completed.future.timeout(const Duration(seconds: 5));
    await done.future.timeout(const Duration(seconds: 5));
    await subscription.cancel();

    final String text = tokens.join();
    final String full = _expectedText(200);
    expect(text, isNotEmpty);
    expect(full.startsWith(text), isTrue);
    expect(text.length, lessThan(full.length));
    expect(completion.errorCode, workerAborted);

    final Cancelled cancellation = events.whereType<Cancelled>().single;
    expect(cancellation.id, 1);
    expect(cancellation.started, isTrue);
    _expectNoTokensAfterCompletion(events);
  });

  test('a stale cancellation cannot affect a newer generation', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 5, tokensPerTick: 5),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final String first = await client.generate(id: 1, prompt: 'a').join();
    expect(first, _expectedText(5));

    // Generation 1 has already completed: this cancellation is stale. The id
    // must be rejected locally rather than revived as an empty stream.
    client.cancel(1);
    await expectLater(
      client.generate(id: 1, prompt: 'reuse'),
      emitsError(isA<WorkerRequestException>()),
    );

    final String second = await client.generate(id: 2, prompt: 'b').join();
    expect(second, _expectedText(5));

    // Even after the delayed Cancelled event arrives, reuse is still refused.
    await expectLater(
      client.generate(id: 1, prompt: 'reuse again'),
      emitsError(isA<WorkerRequestException>()),
    );
    await subscription.cancel();

    final Cancelled cancellation = events.whereType<Cancelled>().single;
    expect(cancellation.id, 1);
    expect(cancellation.started, isFalse);
    expect(cancellation.reason, contains('already completed'));

    // Generation 1 was reaped when generation 2 started, not when it completed.
    expect(
      events.whereType<Reaped>().map((Reaped event) => event.id),
      contains(1),
    );
  });

  test('a completed generation id cannot be reused', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 3, tokensPerTick: 3),
    );

    await client.generate(id: 7, prompt: 'first').join();

    await expectLater(
      client.generate(id: 7, prompt: 'second'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.reason,
          'reason',
          contains('stale'),
        ),
      ),
    );
  });

  test('a start request while busy is rejected deterministically', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 50, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 10),
      maxTokensPerBatch: 1,
    );

    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    final Future<String> firstFuture =
        client.generate(id: 1, prompt: 'first').join();

    // Do not issue the second request until the first generation is provably
    // active. With one token per 10 ms tick it stays active for 500 ms.
    await started.timeout(const Duration(seconds: 5));

    await expectLater(
      client.generate(id: 2, prompt: 'second'),
      emitsError(
        isA<WorkerRequestException>()
            .having(
              (WorkerRequestException error) => error.reason,
              'reason',
              contains('busy'),
            )
            .having(
              (WorkerRequestException error) => error.kind,
              'kind',
              FailureKind.busy,
            ),
      ),
    );

    // A duplicate of the active id is rejected locally, before the worker.
    await expectLater(
      client.generate(id: 1, prompt: 'duplicate'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.kind,
          'kind',
          FailureKind.duplicate,
        ),
      ),
    );

    expect(await firstFuture, _expectedText(50));
  });

  test('close during generation drains tokens, completes, then closes',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 400, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 5),
      maxTokensPerBatch: 2,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    final Completer<void> firstToken = Completer<void>();
    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    client.generate(id: 1, prompt: 'p').listen(
      (String token) {
        tokens.add(token);
        if (!firstToken.isCompleted) {
          firstToken.complete();
        }
      },
      onDone: done.complete,
      onError: done.completeError,
    );

    await started.timeout(const Duration(seconds: 5));
    // Close only after generation has actually produced output; otherwise the
    // cancel may win the race and there is nothing to drain.
    await firstToken.future.timeout(const Duration(seconds: 5));
    final CloseStatus status = await client.close();

    expect(status, CloseStatus.closed);
    await done.future.timeout(const Duration(seconds: 5));
    await client.done.timeout(const Duration(seconds: 5));

    expect(tokens, isNotEmpty);
    expect(_expectedText(400).startsWith(tokens.join()), isTrue);
    expect(events.whereType<Completed>().single.errorCode, workerAborted);
    expect(events.whereType<Closed>(), hasLength(1));
    _expectNoTokensAfterCompletion(events);

    await subscription.cancel();
  });

  test('close timeout is reported without freeing a running generation',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 40,
        tokensPerTick: 1,
        honourCancel: false,
      ),
      pollInterval: const Duration(milliseconds: 5),
      closeTimeout: const Duration(milliseconds: 30),
      maxTokensPerBatch: 1,
    );

    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    client.generate(id: 1, prompt: 'p').listen(
          tokens.add,
          onDone: done.complete,
          onError: done.completeError,
        );

    await started.timeout(const Duration(seconds: 5));
    final CloseStatus status = await client.close();

    expect(status, CloseStatus.timedOut);
    expect(client.closeTimedOut, isTrue);
    expect(client.isClosed, isFalse);

    await done.future.timeout(const Duration(seconds: 5));
    await client.done.timeout(const Duration(seconds: 5));

    expect(tokens.join(), _expectedText(40));
    expect(client.isClosed, isTrue);
  });

  test('unexpected worker termination fails pending generations', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 1000, tokensPerTick: 1),
      maxTokensPerBatch: 4,
    );

    final Future<Object?> failure = _errorOf(
      client.generate(id: 1, prompt: 'p', maxTokens: 1000).toList(),
    );

    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));
    client.debugKill();

    final Object? error = await failure.timeout(const Duration(seconds: 5));
    expect(error, isA<WorkerTerminatedException>());
    expect(client.isTerminated, isTrue);

    // A close after termination settles with the same terminal result and
    // never hangs, and done still completes.
    const CloseStatus closeStatus = CloseStatus.terminated;
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      closeStatus,
    );
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('no tokens are lost across batch boundaries', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 97,
        tokensPerTick: 3,
        tokenPrefix: 'tok',
      ),
    );

    final List<Tokens> batches = <Tokens>[];
    final StreamSubscription<WorkerEvent> subscription = client.events
        .where((WorkerEvent event) => event is Tokens)
        .listen((WorkerEvent event) => batches.add(event as Tokens));

    final String text =
        await client.generate(id: 1, prompt: 'p', maxTokens: 97).join();

    await subscription.cancel();

    expect(text, _expectedText(97, prefix: 'tok'));
    expect(batches.length, greaterThan(1));
    expect(batches.every((Tokens batch) => batch.id == 1), isTrue);
  });

  test('close before the worker is ready settles open and close', () async {
    final LlamafuStreamClient client =
        await _spawn(handshakeDelay: const Duration(milliseconds: 250));
    final Future<Object?> openResult = _errorOf(client.open(modelPath: 'm'));

    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));

    expect(status, CloseStatus.closed);
    expect(
      await openResult.timeout(const Duration(seconds: 5)),
      isA<WorkerOpenException>(),
    );
    expect(client.isClosed, isTrue);
    expect(client.isTerminated, isFalse);
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('close during opening settles both open and close', () async {
    final LlamafuStreamClient client =
        await _spawn(openDelay: const Duration(milliseconds: 250));
    final Completer<void> opening = Completer<void>();
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen((WorkerEvent event) {
      if (event is Opening && !opening.isCompleted) {
        opening.complete();
      }
    });

    final Future<Object?> openResult = _errorOf(client.open(modelPath: 'm'));
    await opening.future.timeout(const Duration(seconds: 5));

    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));

    expect(status, CloseStatus.closed);
    expect(
      await openResult.timeout(const Duration(seconds: 5)),
      isA<WorkerOpenException>(),
    );
    expect(client.isClosed, isTrue);
    await client.done.timeout(const Duration(seconds: 5));
    await subscription.cancel();
  });

  test('termination during opening fails the pending open', () async {
    final LlamafuStreamClient client =
        await _spawn(openDelay: const Duration(milliseconds: 500));
    final Completer<void> opening = Completer<void>();
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen((WorkerEvent event) {
      if (event is Opening && !opening.isCompleted) {
        opening.complete();
      }
    });

    final Future<Object?> openResult = _errorOf(client.open(modelPath: 'm'));
    await opening.future.timeout(const Duration(seconds: 5));
    client.debugKill();

    expect(
      await openResult.timeout(const Duration(seconds: 5)),
      isA<WorkerTerminatedException>(),
    );
    expect(client.isTerminated, isTrue);
    await client.done.timeout(const Duration(seconds: 5));
    await subscription.cancel();
  });

  test('repeated close after a successful close is consistent', () async {
    final LlamafuStreamClient client = await _openClient();

    expect(await client.close(), CloseStatus.closed);
    expect(await client.close(), CloseStatus.closed);
    expect(client.isClosed, isTrue);
  });

  test('repeated close after a timeout reports the same result', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 40,
        tokensPerTick: 1,
        honourCancel: false,
      ),
      pollInterval: const Duration(milliseconds: 5),
      closeTimeout: const Duration(milliseconds: 30),
      maxTokensPerBatch: 1,
    );

    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    final StreamSubscription<String> generation =
        client.generate(id: 1, prompt: 'p').listen(null);

    await started.timeout(const Duration(seconds: 5));
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    expect(await client.close(), CloseStatus.timedOut);

    await client.done.timeout(const Duration(seconds: 5));
    expect(client.isClosed, isTrue);
    // The result stays stable even after the worker finally closed.
    expect(await client.close(), CloseStatus.timedOut);
    await generation.cancel();
  });

  test('a failed backend start leaves the generation id retryable', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 5,
        tokensPerTick: 5,
        failStarts: 1,
      ),
    );

    await expectLater(
      client.generate(id: 1, prompt: 'first'),
      emitsError(
        isA<WorkerRequestException>()
            .having(
              (WorkerRequestException error) => error.kind,
              'kind',
              FailureKind.backendStart,
            )
            .having(
              (WorkerRequestException error) => error.reason,
              'reason',
              contains('failed to start'),
            ),
      ),
    );

    // No generation was accepted, so the same id is retryable.
    expect(
      await client.generate(id: 1, prompt: 'retry').join(),
      _expectedText(5),
    );
    expect(
      await client.generate(id: 2, prompt: 'next').join(),
      _expectedText(5),
    );
  });

  test('Reaped follows Completed and precedes the next Started', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 4, tokensPerTick: 2),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();
    await client.generate(id: 2, prompt: 'b').join();
    await client.close();
    await subscription.cancel();

    final int completed1 =
        events.indexWhere((WorkerEvent e) => e is Completed && e.id == 1);
    final int reaped1 =
        events.indexWhere((WorkerEvent e) => e is Reaped && e.id == 1);
    final int started2 =
        events.indexWhere((WorkerEvent e) => e is Started && e.id == 2);

    expect(completed1, greaterThanOrEqualTo(0));
    expect(reaped1, greaterThan(completed1));
    expect(started2, greaterThan(reaped1));
  });

  test('three sequential generations reap exactly once each', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 3, tokensPerTick: 3),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    for (final int id in <int>[1, 2, 3]) {
      expect(
        await client.generate(id: id, prompt: 'p$id').join(),
        _expectedText(3),
      );
    }

    expect(await client.close(), CloseStatus.closed);
    await client.done.timeout(const Duration(seconds: 5));
    await subscription.cancel();

    for (final int id in <int>[1, 2, 3]) {
      expect(
        events.whereType<Reaped>().where((Reaped e) => e.id == id).length,
        1,
      );
    }

    final int reaped3 =
        events.indexWhere((WorkerEvent e) => e is Reaped && e.id == 3);
    final int closed = events.indexWhere((WorkerEvent e) => e is Closed);
    expect(reaped3, greaterThanOrEqualTo(0));
    expect(closed, greaterThan(reaped3));
  });

  test('an error completion delivers prior tokens then fails the stream',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 2,
        errorAtToken: 5,
        errorCode: -11,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final List<String> tokens = <String>[];
    final Completer<Object?> failure = Completer<Object?>();
    final Completer<void> done = Completer<void>();
    client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) {
        if (!failure.isCompleted) {
          failure.complete(error);
        }
      },
      onDone: () {
        if (!done.isCompleted) {
          done.complete();
        }
      },
    );

    final Object? error =
        await failure.future.timeout(const Duration(seconds: 5));
    await done.future.timeout(const Duration(seconds: 5));
    await subscription.cancel();

    expect(tokens.join(), _expectedText(5));
    expect(
      error,
      isA<WorkerGenerationException>().having(
        (WorkerGenerationException e) => e.errorCode,
        'errorCode',
        -11,
      ),
    );
    _expectNoTokensAfterCompletion(events);
  });

  test('a polling failure fails the generation and keeps handle ownership',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 1,
        throwAtPoll: 0,
        requireCancelAfterPollFailure: true,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Object? error = await _errorOf(
      client.generate(id: 1, prompt: 'p').toList(),
    );
    expect(
      error,
      isA<WorkerGenerationException>().having(
        (WorkerGenerationException e) => e.errorCode,
        'errorCode',
        workerErrorUnknown,
      ),
    );

    // The worker stayed alive, requested cancellation, and the next start
    // reaped the failed generation. The fake rejects a join if cancellation
    // was not requested after the poll failure.
    expect(
      await client.generate(id: 2, prompt: 'next').join(),
      _expectedText(10),
    );
    expect(await client.close(), CloseStatus.closed);
    await subscription.cancel();

    expect(
      events.whereType<Reaped>().map((Reaped e) => e.id),
      contains(1),
    );
    final int completedIndex = events.indexWhere(
      (WorkerEvent event) => event is Completed && event.id == 1,
    );
    final int reapedIndex = events.indexWhere(
      (WorkerEvent event) => event is Reaped && event.id == 1,
    );
    expect(completedIndex, greaterThanOrEqualTo(0));
    expect(reapedIndex, greaterThan(completedIndex));
    _expectNoTokensAfterCompletion(events);
  });

  test('cancelling a subscription stops only its own generation', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 200, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 5),
      maxTokensPerBatch: 1,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Future<Started> started = client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .then((WorkerEvent event) => event as Started);
    final StreamSubscription<String> firstGeneration =
        client.generate(id: 1, prompt: 'a').listen(null);
    await started.timeout(const Duration(seconds: 5));

    final Future<Completed> firstCompleted = client.events
        .firstWhere(
          (WorkerEvent event) => event is Completed && event.id == 1,
        )
        .then((WorkerEvent event) => event as Completed);
    await firstGeneration.cancel();
    await firstCompleted.timeout(const Duration(seconds: 5));

    // The old stream was removed, so its id cannot mask or receive the next
    // generation. It also cannot be reused because it actually started.
    await expectLater(
      client.generate(id: 1, prompt: 'reuse'),
      emitsError(isA<WorkerRequestException>()),
    );

    expect(
      await client.generate(id: 2, prompt: 'b').join(),
      _expectedText(200),
    );
    await subscription.cancel();

    final Cancelled cancellation = events.whereType<Cancelled>().single;
    expect(cancellation.id, 1);
    expect(cancellation.started, isTrue);
    _expectNoTokensAfterCompletion(events);
  });

  test('an unlistened generation does not reserve its id', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 3, tokensPerTick: 3),
    );

    // Creating without listening must leave no dead stream entry behind.
    final Stream<String> abandoned =
        client.generate(id: 5, prompt: 'abandoned');
    expect(abandoned, isNotNull);

    expect(
      await client.generate(id: 5, prompt: 'used').join(),
      _expectedText(3),
    );
  });

  test('invalid and stale ids are rejected before reaching the worker',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 3, tokensPerTick: 3),
    );

    await expectLater(
      client.generate(id: 0, prompt: 'zero'),
      emitsError(isA<WorkerRequestException>()),
    );
    await expectLater(
      client.generate(id: -1, prompt: 'negative'),
      emitsError(isA<WorkerRequestException>()),
    );

    await client.generate(id: 2, prompt: 'first').join();

    await expectLater(
      client.generate(id: 1, prompt: 'lower'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.kind,
          'kind',
          FailureKind.stale,
        ),
      ),
    );
  });

  test('close before open makes a later open fail', () async {
    final LlamafuStreamClient client =
        await _spawn(handshakeDelay: const Duration(milliseconds: 100));

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.closed,
    );
    await expectLater(
      client.open(modelPath: 'm'),
      throwsA(isA<StateError>()),
    );
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('a failed open can be retried', () async {
    final LlamafuStreamClient client =
        await _spawn(backend: const FakeBackendConfig(failOpens: 1));

    await expectLater(
      client.open(modelPath: 'm'),
      throwsA(isA<WorkerOpenException>()),
    );
    expect(client.isOpen, isFalse);

    await client.open(modelPath: 'm');
    expect(client.isOpen, isTrue);
    expect(await client.close(), CloseStatus.closed);
  });

  test('a release failure is reported instead of a clean close', () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(failRelease: true),
    );
    await client.open(modelPath: 'm');

    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));

    expect(status, CloseStatus.cleanupFailed);
    expect(client.cleanupError, contains('release'));
    expect(client.isClosed, isTrue);
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('a release failure preserves the completed join truth', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        failRelease: true,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'p').join();
    expect(events.whereType<Completed>(), hasLength(1));

    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));
    await client.done.timeout(const Duration(seconds: 5));
    await subscription.cancel();

    // The join returned before the release failed, so the reap is truthful.
    expect(
        events.whereType<Reaped>().map((Reaped event) => event.id), <int>[1]);
    expect(events.whereType<CleanupFailed>(), hasLength(1));
    expect(events.whereType<Closed>(), isEmpty);
    expect(status, CloseStatus.cleanupFailed);
  });

  test('a clean close does not race into a termination report', () async {
    final LlamafuStreamClient client = await _spawn();
    await client.open(modelPath: 'm');
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.closed,
    );
    expect(client.isTerminated, isFalse);
    expect(client.isClosed, isTrue);
    expect(client.isOpen, isFalse);
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('cancel before generate does not poison the accepted generation',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 5, tokensPerTick: 5),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    // The cancel request reaches the worker before the start request. Its
    // Cancelled(started: false) acknowledgement must not destroy the stream
    // that is created while the start is still in flight.
    client.cancel(5);
    final String text = await client.generate(id: 5, prompt: 'p').join();
    expect(text, _expectedText(5));

    await subscription.cancel();

    final Cancelled cancellation = events.whereType<Cancelled>().single;
    expect(cancellation.id, 5);
    expect(cancellation.started, isFalse);
    expect(
      events.whereType<Completed>().single.errorCode,
      workerSuccess,
    );
  });

  test('a join failure during start is not reported as Reaped', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        failJoins: 1,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();

    await expectLater(
      client.generate(id: 2, prompt: 'b'),
      emitsError(
        isA<WorkerRequestException>()
            .having(
              (WorkerRequestException error) => error.kind,
              'kind',
              FailureKind.backendStart,
            )
            .having(
              (WorkerRequestException error) => error.reason,
              'reason',
              contains('join failure'),
            ),
      ),
    );

    expect(
      events.whereType<Reaped>().where((Reaped event) => event.id == 1),
      isEmpty,
    );

    // The retry performs a genuine join and then starts the same id.
    expect(
      await client.generate(id: 2, prompt: 'b').join(),
      _expectedText(3),
    );
    await subscription.cancel();

    expect(
      events.whereType<Reaped>().where((Reaped event) => event.id == 1).length,
      1,
    );
    final int reaped = events.indexWhere(
      (WorkerEvent event) => event is Reaped && event.id == 1,
    );
    final int started = events.indexWhere(
      (WorkerEvent event) => event is Started && event.id == 2,
    );
    expect(reaped, greaterThanOrEqualTo(0));
    expect(started, greaterThan(reaped));
  });

  test('a join failure during close reports cleanup failure', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        failJoins: 1,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();
    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));

    expect(status, CloseStatus.cleanupFailed);
    expect(client.cleanupError, contains('join failure'));
    expect(client.isClosed, isTrue);
    await client.done.timeout(const Duration(seconds: 5));
    await subscription.cancel();

    expect(events.whereType<Reaped>(), isEmpty);
    expect(events.whereType<Closed>(), isEmpty);
  });

  test('a poll failure defers cleanup until close joins and releases',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 1,
        throwAtPoll: 0,
        requireCancelAfterPollFailure: true,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Object? error = await _errorOf(
      client.generate(id: 1, prompt: 'p').toList(),
    );
    expect(error, isA<WorkerGenerationException>());

    // No join or release has happened yet: ownership is still retained.
    expect(events.whereType<Reaped>(), isEmpty);
    expect(events.whereType<Closed>(), isEmpty);

    expect(await client.close(), CloseStatus.closed);
    await subscription.cancel();

    expect(
      events.whereType<Reaped>().map((Reaped event) => event.id),
      <int>[1],
    );
    expect(events.whereType<Closed>(), hasLength(1));
  });

  test('a failed open releases a partial handle before retry', () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(failOpensAfterAllocation: 1),
    );

    await expectLater(
      client.open(modelPath: 'm'),
      throwsA(isA<WorkerOpenException>()),
    );
    expect(client.isOpen, isFalse);

    // The fake refuses a second open while the partial handle is retained, so
    // this retry only succeeds if the worker released it after the failure.
    await client.open(modelPath: 'm');
    expect(client.isOpen, isTrue);
    expect(await client.close(), CloseStatus.closed);
  });

  test('a fatal isolate error reaches the error listener', () async {
    final LlamafuStreamClient client = await _spawn(
      crashAfter: const Duration(milliseconds: 50),
    );
    addTearDown(client.debugKill);

    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isTerminated, isTrue);
    expect(client.isAbandoned, isFalse);
    expect(await client.close(), CloseStatus.terminated);
  });

  test('an outer close timeout while opening settles open and done', () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(blockOpen: true, gatePort: gate.sendPort),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(client.debugKill);
    addTearDown(gate.close);

    final Completer<void> opening = Completer<void>();
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen((WorkerEvent event) {
      if (event is Opening && !opening.isCompleted) {
        opening.complete();
      }
    });

    final Future<Object?> openResult = _errorOf(client.open(modelPath: 'm'));
    await opening.future.timeout(const Duration(seconds: 5));
    // Deterministic: wait until the fake is actually blocked inside open.
    await gate.expect('open');

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    expect(
      await openResult.timeout(const Duration(seconds: 5)),
      isA<WorkerCloseTimeoutException>(),
    );
    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
    expect(client.isTerminated, isFalse);
    expect(await client.close(), CloseStatus.timedOut);
    await subscription.cancel();
  });

  test('an outer close timeout while joining settles done without Closed',
      () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        blockRelease: true,
        gatePort: gate.sendPort,
      ),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(client.debugKill);
    addTearDown(gate.close);

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.open(modelPath: 'm');
    expect(
      await client.generate(id: 1, prompt: 'p').join(),
      _expectedText(3),
    );
    final Future<CloseStatus> closing = client.close();
    // Deterministic: the worker is blocked inside release before we assert.
    await gate.expect('release');
    expect(
      await closing.timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
    expect(await client.close(), CloseStatus.timedOut);
    await subscription.cancel();

    expect(events.whereType<Reaped>(), isEmpty);
    expect(events.whereType<Closed>(), isEmpty);
  });

  test('an outer close timeout while starting settles its stream', () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        blockStartAfter: 1,
        gatePort: gate.sendPort,
      ),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(client.debugKill);
    addTearDown(gate.close);

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.open(modelPath: 'm');
    await client.generate(id: 1, prompt: 'a').join();
    final Future<Object?> second =
        _errorOf(client.generate(id: 2, prompt: 'b').toList());
    // Deterministic: the worker is blocked inside start before we assert.
    await gate.expect('start');

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    expect(
      await second.timeout(const Duration(seconds: 5)),
      isA<WorkerCloseTimeoutException>(),
    );
    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isAbandoned, isTrue);
    expect(await client.close(), CloseStatus.timedOut);
    await subscription.cancel();

    expect(
      events.whereType<Started>().where((Started event) => event.id == 2),
      isEmpty,
    );
    expect(events.whereType<Reaped>(), isEmpty);
    expect(events.whereType<Closed>(), isEmpty);
  });

  test('concurrent close calls return the same result', () async {
    final LlamafuStreamClient client = await _openClient();

    final List<CloseStatus> statuses = await Future.wait(<Future<CloseStatus>>[
      client.close(),
      client.close(),
      client.close(),
    ]).timeout(const Duration(seconds: 5));

    expect(statuses, everyElement(CloseStatus.closed));
    expect(client.isClosed, isTrue);
  });

  test('concurrent close calls settle together on an outer timeout', () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(blockRelease: true),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(client.debugKill);

    await client.open(modelPath: 'm');

    // Both callers must share the timeout-wrapped future. A bare completer
    // future for the second caller would never settle when the first caller's
    // outer timeout is what finishes the close.
    final List<CloseStatus> statuses = await Future.wait(<Future<CloseStatus>>[
      client.close(),
      client.close(),
    ]).timeout(const Duration(seconds: 5));

    expect(statuses, everyElement(CloseStatus.timedOut));
    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
    await client.done.timeout(const Duration(seconds: 5));
    expect(await client.close(), CloseStatus.timedOut);
  });

  // ---------------------------------------------------------------------------
  // Assignment 002E.2 failure paths
  // ---------------------------------------------------------------------------

  test('a successful join before a rejected start reaps exactly once',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        failStarts: 1,
        failStartsAfter: 1,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();

    final Future<Reaped> reaped = client.events
        .firstWhere((WorkerEvent event) => event is Reaped)
        .then((WorkerEvent event) => event as Reaped);
    final Future<Completed> completed2 = client.events
        .firstWhere((WorkerEvent event) => event is Completed && event.id == 2)
        .then((WorkerEvent event) => event as Completed);

    // The join succeeds, then the new start is rejected. Reaped(1) must still
    // be emitted, before Failed(2).
    await expectLater(
      client.generate(id: 2, prompt: 'b'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.kind,
          'kind',
          FailureKind.backendStart,
        ),
      ),
    );

    expect((await reaped.timeout(const Duration(seconds: 5))).id, 1);

    // The id was not consumed, so the retry starts it.
    expect(
      await client.generate(id: 2, prompt: 'retry').join(),
      _expectedText(3),
    );
    await completed2.timeout(const Duration(seconds: 5));

    expect(
      events.whereType<Reaped>().where((Reaped event) => event.id == 1).length,
      1,
      reason: 'a join that succeeded must be reported exactly once',
    );
    final int reapedIndex = events.indexWhere(
      (WorkerEvent event) => event is Reaped && event.id == 1,
    );
    final int failedIndex = events.indexWhere(
      (WorkerEvent event) => event is Failed && event.id == 2,
    );
    expect(reapedIndex, greaterThanOrEqualTo(0));
    expect(failedIndex, greaterThan(reapedIndex));

    await subscription.cancel();
  });

  test('an inner CloseTimeout does not disable outer abandonment', () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(
        tokenCount: 1000,
        tokensPerTick: 1,
        honourCancel: false,
        gatePort: gate.sendPort,
      ),
      pollInterval: const Duration(milliseconds: 5),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
      blockAfterCloseTimeout: true,
      maxTokensPerBatch: 1,
    );
    addTearDown(client.debugKill);
    addTearDown(gate.close);

    await client.open(modelPath: 'm');

    final Completer<void> done = Completer<void>();
    Object? streamError;
    client.generate(id: 1, prompt: 'p').listen(
          null,
          onError: (Object error) => streamError = error,
          onDone: done.complete,
        );
    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));

    // The worker acknowledges the inner timeout, so close() reports timedOut
    // promptly...
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );

    // ...and then blocks forever inside synchronous work.
    await gate.expect('close-timeout');
    expect(client.isAbandoned, isFalse);

    // The independent abandonment timer must still fire.
    await client.done.timeout(const Duration(seconds: 5));
    await done.future.timeout(const Duration(seconds: 5));

    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
    expect(client.isTerminated, isFalse);
    expect(streamError, isA<WorkerCloseTimeoutException>());
    expect(await client.close(), CloseStatus.timedOut);
  });

  test('late worker termination after abandonment changes nothing', () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(
        blockRelease: true,
        gatePort: gate.sendPort,
      ),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(gate.close);

    await client.open(modelPath: 'm');
    final Future<CloseStatus> closing = client.close();
    await gate.expect('release');
    expect(
      await closing.timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    await client.done.timeout(const Duration(seconds: 5));
    expect(client.isAbandoned, isTrue);

    client.debugKill();
    // No public event reports an isolate exit after abandonment; a short delay
    // is the only way to let the exit listener run.
    await _pump(100);

    expect(client.isTerminated, isFalse);
    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
    expect(await client.close(), CloseStatus.timedOut);
  });

  test('a failed open whose cleanup fails refuses retry until close', () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(
        failOpensAfterAllocation: 1,
        failRelease: true,
      ),
    );

    await expectLater(
      client.open(modelPath: 'm'),
      throwsA(isA<WorkerOpenException>()),
    );
    expect(client.isOpen, isFalse);

    // Ownership is uncertain: the partial handle could not be released, so a
    // retry must be refused rather than overwrite it.
    await expectLater(
      client.open(modelPath: 'm'),
      throwsA(
        isA<WorkerOpenException>().having(
          (WorkerOpenException error) => error.message,
          'message',
          contains('not cleaned up'),
        ),
      ),
    );

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.cleanupFailed,
    );
    expect(client.isCleanupFailed, isTrue);
  });

  test('close during a blocked failed-open cleanup abandons after timeout',
      () async {
    final _Gate gate = _Gate();
    final LlamafuStreamClient client = await _spawn(
      backend: FakeBackendConfig(
        failOpensAfterAllocation: 1,
        blockRelease: true,
        gatePort: gate.sendPort,
      ),
      closeTimeout: const Duration(milliseconds: 50),
      outerCloseTimeout: const Duration(milliseconds: 200),
    );
    addTearDown(client.debugKill);
    addTearDown(gate.close);

    final Future<Object?> openResult = _errorOf(client.open(modelPath: 'm'));
    await gate.expect('release');

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.timedOut,
    );
    expect(
      await openResult.timeout(const Duration(seconds: 5)),
      isA<WorkerCloseTimeoutException>(),
    );
    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isAbandoned, isTrue);
    expect(client.isClosed, isFalse);
  });

  test('a cleanup failure errors a generation that is still open', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 1000, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 10),
      maxTokensPerBatch: 1,
    );

    final Completer<void> done = Completer<void>();
    Object? streamError;
    client.generate(id: 1, prompt: 'p').listen(
          null,
          onError: (Object error) => streamError = error,
          onDone: done.complete,
        );
    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));

    client.debugDeliverEvent(const CleanupFailed('simulated cleanup failure'));

    await done.future.timeout(const Duration(seconds: 5));
    expect(streamError, isA<WorkerCleanupException>());
    expect(client.isCleanupFailed, isTrue);
    expect(client.isClosed, isTrue);
    expect(await client.close(), CloseStatus.cleanupFailed);
  });

  test('an unexpected close errors a generation that is still open', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 1000, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 10),
      maxTokensPerBatch: 1,
    );

    final Completer<void> done = Completer<void>();
    Object? streamError;
    client.generate(id: 1, prompt: 'p').listen(
          null,
          onError: (Object error) => streamError = error,
          onDone: done.complete,
        );
    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));

    client.debugDeliverEvent(const Closed());

    await done.future.timeout(const Duration(seconds: 5));
    expect(streamError, isA<WorkerTerminatedException>());
    expect(client.isClosed, isTrue);
    expect(client.isCleanupFailed, isFalse);
    expect(await client.close(), CloseStatus.closed);
  });

  test('a start that skips the pending join reports cleanup failure, not Reaped',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        startWithoutJoin: true,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();

    await expectLater(
      client.generate(id: 2, prompt: 'b'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.reason,
          'reason',
          contains('lifecycle violation'),
        ),
      ),
    );

    // The join was not proven, so no Reaped event may be emitted.
    expect(events.whereType<Reaped>(), isEmpty);

    // The worker refuses further generations until it is closed.
    await expectLater(
      client.generate(id: 3, prompt: 'c'),
      emitsError(
        isA<WorkerRequestException>().having(
          (WorkerRequestException error) => error.reason,
          'reason',
          contains('faulted'),
        ),
      ),
    );

    // Closing cannot prove which generation the backend joined. It must not
    // invent a Reaped event for generation 1; the lifecycle identity is
    // unprovable, so cleanup is reported as failed.
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.cleanupFailed,
    );
    expect(client.isCleanupFailed, isTrue);
    expect(events.whereType<Reaped>(), isEmpty);
    await subscription.cancel();
  });

  test('a lifecycle fault cancels the generation it refuses to own', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 3,
        tokensPerTick: 3,
        startWithoutJoin: true,
        failCancels: 1,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    await client.generate(id: 1, prompt: 'a').join();

    final Future<CancelFailed> cancelFailed = client.events
        .firstWhere((WorkerEvent event) => event is CancelFailed)
        .then((WorkerEvent event) => event as CancelFailed);

    await expectLater(
      client.generate(id: 2, prompt: 'b'),
      emitsError(isA<WorkerRequestException>()),
    );

    // The refused generation was still started by the backend, so the worker
    // must ask it to stop instead of leaving an untracked generation running.
    final CancelFailed failure =
        await cancelFailed.timeout(const Duration(seconds: 5));
    expect(failure.id, 2);
    expect(failure.message, contains('lifecycle fault'));

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.cleanupFailed,
    );
    await subscription.cancel();
  });

  test('a cancellation exception during stop does not fail the generation',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 6,
        tokensPerTick: 1,
        failCancels: 1,
      ),
      pollInterval: const Duration(milliseconds: 10),
      maxTokensPerBatch: 1,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Future<CancelFailed> cancelFailed = client.events
        .firstWhere((WorkerEvent event) => event is CancelFailed)
        .then((WorkerEvent event) => event as CancelFailed);

    final Future<String> text = client.generate(id: 1, prompt: 'p').join();
    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));

    client.cancel(1);

    final CancelFailed failure =
        await cancelFailed.timeout(const Duration(seconds: 5));
    expect(failure.id, 1);
    expect(failure.message, contains('cancel failed'));

    // The stop did not succeed, so no Cancelled event may claim it did.
    expect(events.whereType<Cancelled>(), isEmpty);
    // Ownership is retained and the generation finishes normally.
    expect(await text.timeout(const Duration(seconds: 5)), _expectedText(6));

    await subscription.cancel();
  });

  test('a cancellation exception during close still closes the worker',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 1,
        failCancels: 1,
      ),
      pollInterval: const Duration(milliseconds: 5),
      closeTimeout: const Duration(seconds: 1),
      maxTokensPerBatch: 1,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Future<String> text = client.generate(id: 1, prompt: 'p').join();
    await client.events
        .firstWhere((WorkerEvent event) => event is Started)
        .timeout(const Duration(seconds: 5));

    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.closed,
    );

    expect(events.whereType<CancelFailed>(), hasLength(1));
    expect(events.whereType<Cancelled>(), isEmpty);
    expect(await text.timeout(const Duration(seconds: 5)), _expectedText(10));
    await client.done.timeout(const Duration(seconds: 5));

    await subscription.cancel();
  });

  test('a cancellation exception during a poll failure is reported truthfully',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 1,
        throwAtPoll: 0,
        requireCancelAfterPollFailure: true,
        failCancels: 1,
      ),
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> subscription =
        client.events.listen(events.add);

    final Object? error = await _errorOf(
      client.generate(id: 1, prompt: 'p').toList(),
    );
    expect(error, isA<WorkerGenerationException>());

    expect(events.whereType<CancelFailed>(), hasLength(1));

    // The cancel failed, so the fake refuses the join: cleanup must not claim
    // success.
    expect(
      await client.close().timeout(const Duration(seconds: 5)),
      CloseStatus.cleanupFailed,
    );
    expect(events.whereType<Closed>(), isEmpty);
    expect(events.whereType<Reaped>(), isEmpty);

    await subscription.cancel();
  });

  test('repeated close after a cleanup failure is stable', () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(failRelease: true),
    );
    await client.open(modelPath: 'm');

    expect(await client.close(), CloseStatus.cleanupFailed);
    expect(await client.close(), CloseStatus.cleanupFailed);
    expect(await client.close(), CloseStatus.cleanupFailed);

    expect(client.isCleanupFailed, isTrue);
    expect(client.isClosed, isTrue);
    await client.done.timeout(const Duration(seconds: 5));
  });

  test('every public future settles exactly once on a cleanup failure',
      () async {
    final LlamafuStreamClient client = await _spawn(
      backend: const FakeBackendConfig(failRelease: true),
    );
    await client.open(modelPath: 'm');

    int doneCount = 0;
    unawaited(client.done.then((_) => doneCount++));

    final List<CloseStatus> statuses = await Future.wait(
      <Future<CloseStatus>>[client.close(), client.close(), client.close()],
    ).timeout(const Duration(seconds: 5));

    expect(statuses, everyElement(CloseStatus.cleanupFailed));
    await client.done.timeout(const Duration(seconds: 5));
    expect(doneCount, 1);
  });

  // ---------------------------------------------------------------------------
  // Assignment 002E.4 backpressure
  // ---------------------------------------------------------------------------

  test('a paused consumer stops the worker at the outstanding window', () async {
    const int window = 3;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 12, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 2),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    Object? streamError;

    final StreamSubscription<String> subscription =
        client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) => streamError = error,
      onDone: done.complete,
    );
    // Pause before the worker can deliver anything.
    subscription.pause();

    await _waitFor(
      () => events.whereType<Tokens>().length == window,
      reason: 'worker did not fill the outstanding window',
    );
    // The worker must not exceed the window while nothing is acknowledged.
    await _pump(60);
    expect(events.whereType<Tokens>().length, window);
    expect(tokens, isEmpty);

    subscription.resume();
    await done.future.timeout(const Duration(seconds: 5));

    expect(streamError, isNull);
    expect(tokens.join(), _expectedText(12));
    expect(events.whereType<Tokens>().length, 12);
    await eventsSub.cancel();
  });

  test('a slow consumer loses nothing and never overruns the window', () async {
    const int window = 2;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 10, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 2),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    Object? streamError;

    late final StreamSubscription<String> subscription;
    subscription = client.generate(id: 1, prompt: 'p').listen(
      (String token) {
        tokens.add(token);
        // Simulate a consumer that needs time per token. Pausing from onData
        // defers the remaining buffered events until resume.
        if (!subscription.isPaused) {
          subscription.pause();
          Future<void>.delayed(
            const Duration(milliseconds: 3),
            subscription.resume,
          );
        }
      },
      onError: (Object error) => streamError = error,
      onDone: done.complete,
    );

    await done.future.timeout(const Duration(seconds: 10));
    expect(streamError, isNull);
    expect(tokens.join(), _expectedText(10));
    expect(events.whereType<Tokens>().length, 10);
    await eventsSub.cancel();
  });

  test('cancelling while paused drops held batches and completes', () async {
    const int window = 2;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 50, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 2),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    Object? streamError;

    final StreamSubscription<String> subscription =
        client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) => streamError = error,
      onDone: done.complete,
    );
    subscription.pause();

    await _waitFor(() => events.whereType<Tokens>().length == window);
    client.cancel(1);
    // A paused Dart subscription buffers even its terminal event until it is
    // resumed. Resuming must not replay the discarded held text.
    subscription.resume();

    await done.future.timeout(const Duration(seconds: 5));
    expect(streamError, isNull);
    // The paused consumer asked to stop, so the held text is discarded.
    expect(tokens, isEmpty);
    expect(events.whereType<Cancelled>().single.started, isTrue);
    expect(
      events.whereType<Completed>().single.errorCode,
      workerAborted,
    );
    await eventsSub.cancel();
  });

  test('close while the window is full discards held batches', () async {
    const int window = 2;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 50, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 2),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    Object? streamError;

    final StreamSubscription<String> subscription =
        client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) => streamError = error,
      onDone: done.complete,
    );
    subscription.pause();

    await _waitFor(() => events.whereType<Tokens>().length == window);
    final CloseStatus status =
        await client.close().timeout(const Duration(seconds: 5));

    expect(status, CloseStatus.closed);
    // Terminal delivery is buffered behind the pause; resuming must not replay
    // the batches that close discarded.
    subscription.resume();
    await done.future.timeout(const Duration(seconds: 5));
    expect(streamError, isNull);
    expect(tokens, isEmpty);
    expect(client.isClosed, isTrue);
    expect(client.isOpen, isFalse);
    await eventsSub.cancel();
  });

  test('client delivery overflow fails explicitly instead of growing',
      () async {
    const int window = 2;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 100, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 5),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<Object?> failure = Completer<Object?>();
    final Completer<void> done = Completer<void>();

    final StreamSubscription<String> subscription =
        client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) {
        if (!failure.isCompleted) {
          failure.complete(error);
        }
      },
      onDone: done.complete,
    );
    subscription.pause();

    await _waitFor(() => events.whereType<Tokens>().length == window);
    // A conforming worker never sends this, but a protocol violation must be
    // an explicit error rather than an unbounded buffer.
    client.debugDeliverEvent(const Tokens(1, 'overflow', 3));
    // The overflow closes the controller while the subscription is paused, so
    // the error and done are only delivered once the consumer resumes.
    subscription.resume();

    final Object? error =
        await failure.future.timeout(const Duration(seconds: 5));
    expect(error, isA<WorkerBufferOverflowException>());
    await done.future.timeout(const Duration(seconds: 5));
    expect(tokens, isEmpty);

    expect(await client.close(), CloseStatus.closed);
    await eventsSub.cancel();
  });

  test('a native queue overflow is reported with prior tokens preserved',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 10,
        tokensPerTick: 1,
        queueOverflowAtToken: 3,
      ),
      maxTokensPerBatch: 1,
    );

    final List<String> tokens = <String>[];
    final Completer<Object?> failure = Completer<Object?>();
    final Completer<void> done = Completer<void>();
    client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) {
        if (!failure.isCompleted) {
          failure.complete(error);
        }
      },
      onDone: done.complete,
    );

    final Object? error =
        await failure.future.timeout(const Duration(seconds: 5));
    await done.future.timeout(const Duration(seconds: 5));

    expect(tokens.join(), _expectedText(3));
    expect(
      error,
      isA<WorkerGenerationException>().having(
        (WorkerGenerationException e) => e.errorCode,
        'errorCode',
        workerQueueFull,
      ),
    );
  });

  test('consecutive generations respect the window independently', () async {
    const int window = 2;
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 6, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 2),
      maxTokensPerBatch: 1,
      maxOutstandingBatches: window,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);

    final List<String> first = <String>[];
    final Completer<void> firstDone = Completer<void>();
    final StreamSubscription<String> firstSub =
        client.generate(id: 1, prompt: 'a').listen(
      first.add,
      onDone: firstDone.complete,
    );
    firstSub.pause();
    await _waitFor(
      () => events.whereType<Tokens>().where((t) => t.id == 1).length == window,
    );
    firstSub.resume();
    await firstDone.future.timeout(const Duration(seconds: 5));
    expect(first.join(), _expectedText(6));

    expect(
      await client.generate(id: 2, prompt: 'b').join(),
      _expectedText(6),
    );
    await eventsSub.cancel();
  });

  // ---------------------------------------------------------------------------
  // Assignment 002E.4 lifecycle and byte-batch regressions
  // ---------------------------------------------------------------------------

  test('cancelling immediately after listen stops the generation', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 200, tokensPerTick: 1),
      pollInterval: const Duration(milliseconds: 5),
      maxTokensPerBatch: 1,
    );

    final List<WorkerEvent> events = <WorkerEvent>[];
    final StreamSubscription<WorkerEvent> eventsSub =
        client.events.listen(events.add);
    final List<String> tokens = <String>[];
    final Completer<void> done = Completer<void>();
    Object? streamError;

    client.generate(id: 1, prompt: 'p').listen(
      tokens.add,
      onError: (Object error) => streamError = error,
      onDone: done.complete,
    );
    // Start and Cancel travel over the same port, so the worker sees them in
    // this order even though Started has not been observed yet.
    client.cancel(1);

    await done.future.timeout(const Duration(seconds: 5));
    expect(streamError, isNull);
    expect(tokens.length, lessThan(200));
    expect(
      events.whereType<Completed>().single.errorCode,
      workerAborted,
    );
    expect(events.whereType<Cancelled>().single.started, isTrue);
    await eventsSub.cancel();
  });

  test('maxBatchBytes measures UTF-8 bytes, not UTF-16 code units', () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 6,
        tokensPerTick: 1,
        tokenPrefix: '\u00e9',
      ),
      maxTokensPerBatch: 32,
      // Two 'éN ' tokens are 6 UTF-16 code units but 8 UTF-8 bytes.
      maxBatchBytes: 6,
    );

    final List<Tokens> batches = <Tokens>[];
    final StreamSubscription<WorkerEvent> eventsSub = client.events
        .where((WorkerEvent event) => event is Tokens)
        .listen((WorkerEvent event) => batches.add(event as Tokens));

    final String text =
        await client.generate(id: 1, prompt: 'p').join();
    await eventsSub.cancel();

    expect(text, _expectedText(6, prefix: '\u00e9'));
    expect(batches, hasLength(6), reason: 'byte limit must split every token');
    for (final Tokens batch in batches) {
      expect(utf8.encode(batch.text).length, lessThanOrEqualTo(6));
    }
  });

  test('a single multibyte token larger than the byte budget stays intact',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(
        tokenCount: 4,
        tokensPerTick: 1,
        tokenPrefix: '\u{1F642}',
      ),
      maxTokensPerBatch: 32,
      // One emoji alone is 4 UTF-8 bytes. Tokens are never split, so every
      // batch must still contain a complete, decodable token.
      maxBatchBytes: 1,
    );

    final List<Tokens> batches = <Tokens>[];
    final StreamSubscription<WorkerEvent> eventsSub = client.events
        .where((WorkerEvent event) => event is Tokens)
        .listen((WorkerEvent event) => batches.add(event as Tokens));

    final String text =
        await client.generate(id: 1, prompt: 'p').join();
    await eventsSub.cancel();

    expect(text, _expectedText(4, prefix: '\u{1F642}'));
    expect(batches, hasLength(4));
    for (int i = 0; i < batches.length; i++) {
      expect(batches[i].text, '\u{1F642}$i ');
      expect(utf8.decode(utf8.encode(batches[i].text)), batches[i].text);
    }
  });

  test('duplicate and late terminal events cannot change settled state',
      () async {
    final LlamafuStreamClient client = await _openClient(
      backend: const FakeBackendConfig(tokenCount: 3, tokensPerTick: 3),
    );

    int doneCount = 0;
    unawaited(client.done.then((_) => doneCount++));
    await client.generate(id: 1, prompt: 'p').join();

    client.debugDeliverEvent(const Closed());
    expect(client.isClosed, isTrue);
    expect(client.isOpen, isFalse);
    expect(await client.close(), CloseStatus.closed);

    // A second terminal event must be a no-op.
    client.debugDeliverEvent(const Closed());
    await client.done.timeout(const Duration(seconds: 5));
    expect(doneCount, 1);
    expect(client.isClosed, isTrue);
    expect(client.isTerminated, isFalse);
  });

  test('a Closed event after termination does not flip isClosed', () async {
    final LlamafuStreamClient client = await _spawn();
    await client.open(modelPath: 'm');
    client.debugKill();
    await client.done.timeout(const Duration(seconds: 5));

    expect(client.isTerminated, isTrue);
    expect(client.isClosed, isFalse);
    expect(client.isOpen, isFalse);

    client.debugDeliverEvent(const Closed());

    expect(client.isClosed, isFalse);
    expect(client.isTerminated, isTrue);
    expect(await client.close(), CloseStatus.terminated);
  });
}
