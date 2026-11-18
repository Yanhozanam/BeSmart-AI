import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:llamafu/src/llamafu_bindings.dart';
import 'package:test/test.dart';

/// Layout and mapping checks for the extended native release contract.
///
/// These tests do not load the native library and are not evidence that the
/// native code was compiled. They prove that the Dart side of the contract
/// matches the documented C layout and never guesses a release state.
void main() {
  group('LlamafuReleaseStatus layout', () {
    test('is 12 bytes with the documented field offsets', () {
      expect(sizeOf<LlamafuReleaseStatus>(), 12);

      final status = calloc<LlamafuReleaseStatus>();
      addTearDown(() => calloc.free(status));

      status.ref
        ..error = 0x11223344
        ..state = 0x55667788
        ..joinAttempted = true
        ..previousJoined = false
        ..released = true
        ..retained = false;

      final bytes = status.cast<Uint8>().asTypedList(12);

      // All supported Android ABIs and the test hosts are little-endian.
      expect(bytes.sublist(0, 4), <int>[0x44, 0x33, 0x22, 0x11]);
      expect(bytes.sublist(4, 8), <int>[0x88, 0x77, 0x66, 0x55]);
      expect(bytes[8], 1); // joinAttempted
      expect(bytes[9], 0); // previousJoined
      expect(bytes[10], 1); // released
      expect(bytes[11], 0); // retained
    });
  });

  group('LlamafuStreamStartStatus layout', () {
    test('is 8 bytes with the documented field offsets', () {
      expect(sizeOf<LlamafuStreamStartStatus>(), 8);

      final status = calloc<LlamafuStreamStartStatus>();
      addTearDown(() => calloc.free(status));

      status.ref
        ..error = 0x11223344
        ..joinAttempted = true
        ..previousJoined = false
        ..started = true
        ..preJoinError = false;

      final bytes = status.cast<Uint8>().asTypedList(8);

      expect(bytes.sublist(0, 4), <int>[0x44, 0x33, 0x22, 0x11]);
      expect(bytes[4], 1); // joinAttempted
      expect(bytes[5], 0); // previousJoined
      expect(bytes[6], 1); // started
      expect(bytes[7], 0); // preJoinError
    });

    test('join failure is distinct from invalid parameters', () {
      expect(LLAMAFU_ERROR_JOIN_FAILED, -40);
      expect(LLAMAFU_ERROR_STREAM_NOT_DRAINED, -41);
      expect(LLAMAFU_ERROR_STREAM_QUEUE_FULL, -42);
      expect(LLAMAFU_ERROR_STREAM_BUSY, -43);
      expect(LLAMAFU_ERROR_COMPLETION_BUSY, -44);
      expect(LLAMAFU_ERROR_JOIN_FAILED, isNot(LLAMAFU_ERROR_INVALID_PARAM));
      expect(LLAMAFU_ERROR_STREAM_BUSY, isNot(LLAMAFU_ERROR_INVALID_PARAM));
      expect(LLAMAFU_ERROR_COMPLETION_BUSY,
          isNot(LLAMAFU_ERROR_STREAM_BUSY));
      expect(LLAMAFU_ERROR_STREAM_BUSY, isNot(LLAMAFU_ERROR_STREAM_NOT_DRAINED));
    });
  });

  group('release disposition mapping', () {
    late Pointer<LlamafuReleaseStatus> status;

    setUp(() {
      status = calloc<LlamafuReleaseStatus>();
    });

    tearDown(() {
      calloc.free(status);
    });

    void setState(int state, {int error = LLAMAFU_SUCCESS}) {
      status.ref
        ..error = error
        ..state = state
        ..joinAttempted = false
        ..previousJoined = false
        ..released = false
        ..retained = false;
    }

    test('null handle is a no-op, not a release', () {
      setState(LLAMAFU_RELEASE_NONE);
      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.none);
      expect(disposition.isConfirmedRelease, isTrue);
      expect(disposition.canRetry, isFalse);
    });

    test('retained handle stays owned and retryable', () {
      setState(LLAMAFU_RELEASE_RETAINED, error: LLAMAFU_ERROR_UNKNOWN);
      status.ref.retained = true;

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.retained);
      expect(disposition.isConfirmedRelease, isFalse);
      expect(disposition.canRetry, isTrue);
    });

    test('released handle is confirmed and not retryable', () {
      setState(LLAMAFU_RELEASE_RELEASED);
      status.ref.released = true;

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.released);
      expect(disposition.isConfirmedRelease, isTrue);
      expect(disposition.canRetry, isFalse);
    });

    test('repeated release is an idempotent confirmed success', () {
      setState(LLAMAFU_RELEASE_ALREADY_RELEASED);
      status.ref.released = true;

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.alreadyReleased);
      expect(disposition.isConfirmedRelease, isTrue);
      expect(disposition.canRetry, isFalse);
    });

    test('destroying handle is consumed and neither retained nor released', () {
      setState(LLAMAFU_RELEASE_DESTROYING,
          error: LLAMAFU_ERROR_RELEASE_INCOMPLETE);

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.consumed);
      expect(disposition.isConfirmedRelease, isFalse);
      expect(disposition.canRetry, isFalse);
      expect(status.ref.retained, isFalse);
      expect(status.ref.released, isFalse);
    });

    test('unknown handle claims no ownership', () {
      setState(LLAMAFU_RELEASE_UNKNOWN, error: LLAMAFU_ERROR_UNKNOWN_HANDLE);

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.unknown);
      expect(disposition.isConfirmedRelease, isFalse);
      expect(disposition.canRetry, isFalse);
      expect(status.ref.retained, isFalse);
      expect(status.ref.released, isFalse);
    });

    test('busy release is retryable but never reported as consumed', () {
      setState(LLAMAFU_RELEASE_BUSY,
          error: LLAMAFU_ERROR_RELEASE_IN_PROGRESS);

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.busy);
      expect(disposition, isNot(ReleaseDisposition.consumed));
      expect(disposition, isNot(ReleaseDisposition.unknown));
      expect(disposition.isConfirmedRelease, isFalse);
      expect(disposition.canRetry, isTrue);
      expect(status.ref.retained, isFalse);
      expect(status.ref.released, isFalse);
    });

    test('busy and retained are the only retryable dispositions', () {
      final List<ReleaseDisposition> retryable = <ReleaseDisposition>[];
      for (final int state in <int>[
        LLAMAFU_RELEASE_NONE,
        LLAMAFU_RELEASE_RETAINED,
        LLAMAFU_RELEASE_RELEASED,
        LLAMAFU_RELEASE_ALREADY_RELEASED,
        LLAMAFU_RELEASE_DESTROYING,
        LLAMAFU_RELEASE_UNKNOWN,
        LLAMAFU_RELEASE_BUSY,
      ]) {
        setState(state);
        if (releaseDispositionOf(status.ref).canRetry) {
          retryable.add(releaseDispositionOf(status.ref));
        }
      }

      expect(retryable, <ReleaseDisposition>[
        ReleaseDisposition.retained,
        ReleaseDisposition.busy,
      ]);
    });

    test('an unrecognised state is never treated as released or retryable', () {
      setState(99);

      final disposition = releaseDispositionOf(status.ref);

      expect(disposition, ReleaseDisposition.unknown);
      expect(disposition.isConfirmedRelease, isFalse);
      expect(disposition.canRetry, isFalse);
    });

    test('join truth survives a later release failure', () {
      status.ref
        ..error = LLAMAFU_ERROR_RELEASE_INCOMPLETE
        ..state = LLAMAFU_RELEASE_DESTROYING
        ..joinAttempted = true
        ..previousJoined = true
        ..released = false
        ..retained = false;

      expect(status.ref.joinAttempted, isTrue);
      expect(status.ref.previousJoined, isTrue);
      expect(releaseDispositionOf(status.ref), ReleaseDisposition.consumed);
      expect(status.ref.retained, isFalse);
      expect(status.ref.released, isFalse);
    });

    test('join failure is retained and does not claim a join', () {
      status.ref
        ..error = LLAMAFU_ERROR_UNKNOWN
        ..state = LLAMAFU_RELEASE_RETAINED
        ..joinAttempted = true
        ..previousJoined = false
        ..released = false
        ..retained = true;

      expect(status.ref.joinAttempted, isTrue);
      expect(status.ref.previousJoined, isFalse);
      expect(releaseDispositionOf(status.ref), ReleaseDisposition.retained);
      expect(status.ref.retained, isTrue);
    });
  });
}
