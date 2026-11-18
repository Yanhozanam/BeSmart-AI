# Assignment 002E.5 — Remediation and Architecture Verification Report

Repository: `C:\Users\HP15s\OneDrive\Desktop\PocketAI`

Scope: independently remediate and verify the defects A–G identified by the
002E.4-V verification pass, re-audit F1–F22, and report the remaining native
validation gap. No Assignment 002F work was started. The inference engine is
**not** declared production-ready.

---

## A. Repository state

### Branch and HEAD

| Point | Branch | HEAD |
|---|---|---|
| Before 002E.5 | `main` | `a959791bde5bec305ce5764d59ed3740abe9d46d` |
| After 002E.5 | `main` | `a959791bde5bec305ce5764d59ed3740abe9d46d` |

The branch and HEAD did not change. No commit, merge, rebase, push, tag, reset,
clean, checkout, stash, or revert was performed. The index remained empty
throughout; `git diff --cached --name-only` produced no output at the end.

### Initial working tree

Same path set as the final working tree below, except that
`ASSIGNMENT_002E_5_REMEDIATION_REPORT.md` did not yet exist. The eight tracked
files were already modified, and the untracked paths were already present, when
002E.5 began. Their contents were edited in place where the defects required it.

### Final working tree

Modified tracked files:

- `lib/providers/chat_provider.dart` (pre-existing user work; not edited here)
- `lib/screens/settings_screen.dart` (pre-existing user work; not edited here)
- `lib/services/llm_service.dart` (pre-existing user work; not edited here)
- `packages/llamafu/android/src/main/cpp/CMakeLists.txt`
- `packages/llamafu/android/src/main/cpp/llamafu.cpp`
- `packages/llamafu/android/src/main/cpp/llamafu.h`
- `packages/llamafu/lib/src/llamafu_base.dart`
- `packages/llamafu/lib/src/llamafu_bindings.dart`

Untracked files and directories:

- `.agents/` (preserved)
- `skills-lock.json` (preserved)
- `packages/llamafu/android/src/main/cpp/backend_lifetime.h`
- `packages/llamafu/android/src/main/cpp/generation_gate.h`
- `packages/llamafu/android/src/main/cpp/handle_registry.h`
- `packages/llamafu/lib/src/worker/`
- `packages/llamafu/test/native/`
- `packages/llamafu/test/native_release_contract_test.dart`
- `packages/llamafu/test/native_source_contract_test.dart`
- `packages/llamafu/test/stream_start_test.dart`
- `packages/llamafu/test/worker_test.dart`
- `ASSIGNMENT_002E_5_REMEDIATION_REPORT.md` (this report)

Deleted files: none.

No unrelated application functionality was modified. The three `lib/` app files
were read to confirm which production APIs the app actually calls
(`Llamafu.init`, `complete`, `completeStream`, `cancelStream`, `close`) and were
not edited.

---

## B. Defect-by-defect results

### A. Shared `llama_context` concurrency

**Original defect.** `llamafu_complete()` did not check whether a streaming
generation was active, and two concurrent `llamafu_complete()` calls were not
serialized. Both could decode into the same `llama_context`, corrupting KV cache
and sampler state.

**Root cause.** There was no per-handle inference ownership. `stream_active`
described only the native stream worker and was not consulted by blocking calls;
blocking calls had no mutual exclusion at all.

**Files and functions.**

- `packages/llamafu/android/src/main/cpp/generation_gate.h` (new):
  `GenerationOwner`, `GenerationGate::try_acquire`, `release`, `owner`.
- `llamafu.cpp`: `Llamafu_s::generation_gate`, `GenerationLock`,
  `GenerationOwnership`, `generation_conflict_error`, `finish_stream`,
  `complete_stream_impl`, `llamafu_complete`, `llamafu_get_embeddings`,
  `llamafu_generate_text`, `llamafu_bench_model`, `llamafu_decode`.
- `llamafu.h`: `LLAMAFU_ERROR_STREAM_BUSY = -43`,
  `LLAMAFU_ERROR_COMPLETION_BUSY = -44`.

**Exact fix.** A per-handle atomic owner token was added. It is deliberately an
atomic CAS token rather than a `std::mutex`, because the stream start call
acquires it and the worker thread releases it; `std::mutex` would require the
same thread to unlock. Blocking entry points take `GenerationOwner::completion`
and return `-44` when a completion already owns the context and `-43` when a
stream does. `complete_stream_impl` first refuses an active stream with `-43`
*before* any join, then takes `GenerationOwner::stream`; a blocking completion
already holding the token yields `-44`. On successful thread creation the start
call calls `generation.relinquish()` and the worker's `GenerationOwnership`
releases the token when the generation fully exits. No call silently queues or
blocks on another generation. The gate is per handle, not global.

**Regression tests.**

- `packages/llamafu/test/native/generation_gate_test.cpp`:
  acquire/reject/release, cross-thread release, 8 threads × 200 rounds behind a
  C++17 barrier with exactly one winner per round, and recovery after rejection.
- `packages/llamafu/test/stream_start_test.dart`:
  `a stream-busy start retries after cancelling the predecessor`,
  `a completion-busy start is not retried or cancelled`.
- `packages/llamafu/test/native_source_contract_test.dart`:
  `one generation token protects the shared context` (verifies all five blocking
  paths take the token and map conflicts to distinct statuses).

**Test evidence.** `generation_gate_test.exe` printed
`GENERATION_GATE_TEST_OK`, exit 0; 20 repeats, 0 failures. Package suite: 116
passed, three consecutive runs. Details in Section F.

**Remaining limitations.** Host-only helper execution; no Android compile or
device run. The gate covers inference entry points that decode/sample. Other
exported context mutators (`llamafu_kv_cache_clear`, state save/load,
`llamafu_set_n_threads`, LoRA adapter application, warmup, logits access) still
require external serialization and are not gated; none is used by the current
app. See Section H.

**Status: FIXED** for the two reported defects, with the residual API risk
documented.

### B. Concurrent release-state handling

**Original defect.** A concurrent release could observe `DESTROYING`/consumed
while the first release was still in its retryable phase and could restore the
handle to `live`. A caller could then discard a handle that was still valid.

**Root cause.** The release state machine had no waiter semantics: the second
call saw “release in progress” and guessed an irreversible outcome, while the
first call could still fail and restore the handle.

**Files and functions.** `handle_registry.h` (`HandleState`, `ClaimResult`,
`HandleRegistry::claim`, `wait_quiescent`, `restore_live`, `mark`);
`llamafu.cpp` (`claim_handle`, `wait_for_handle_quiescence`,
`restore_handle_live`, `mark_handle`, `llamafu_free_checked_ex`,
`write_release_status`); `llamafu.h` (`LlamafuReleaseState`,
`LlamafuReleaseStatus`, timeouts); `llamafu_bindings.dart`
(`ReleaseDisposition.busy`, `releaseDispositionOf`); `llamafu_base.dart`
(`_releaseNative`, `retryRelease`).

**Exact fix.** The state machine now distinguishes `live`, `releasing`,
`released`, and `consumed`, with claim results `claimed`, `missing`,
`already_released`, `in_progress`, and `busy`. A concurrent release waits up to
`LLAMAFU_RELEASE_WAIT_TIMEOUT_MS` (10 s) for the owner to settle and reports the
owner’s actual outcome: released → idempotent success, consumed → `DESTROYING`,
live → the waiter claims and releases, timeout → `LLAMAFU_RELEASE_BUSY` (new
state 6). Quiescence is bounded by `LLAMAFU_RELEASE_QUIESCE_TIMEOUT_MS` (5 s);
on timeout the handle is restored to `live`, reported `RETAINED`, and no
teardown starts. Teardown marks `consumed` before freeing anything. The join
truth (`join_attempted`, `previous_joined`) is reported independently of the
release truth. Released shells are never deleted (see Defect F).
`ReleaseDisposition.busy` is retryable and is never treated as consumed.

**Regression tests.**

- `packages/llamafu/test/native/handle_registry_test.cpp`: unknown handles,
  lease-blocked teardown, first release success, waiter observing restored
  `live`, waiter observing `released`, waiter observing `consumed`, join-failure
  restore, and unsettled-owner `busy`.
- `packages/llamafu/test/native_release_contract_test.dart`: 12-byte layout,
  join truth, null release, retained/released/repeated/destroying/unknown states,
  busy retryability, and “busy and retained are the only retryable
  dispositions”.
- `packages/llamafu/test/stream_start_test.dart`: five release-recovery tests
  (busy retry, retained retry, consumed never retried, exception keeps
  ownership, double close releases once).

**Test evidence.** `handle_registry_test.exe` printed
`HANDLE_REGISTRY_TEST_OK`, exit 0; 20 repeats, 0 failures. Dart release tests 14
passed; stream/release tests 19 passed. Details in Section F.

**Remaining limitations.** Wait timeouts are wall-clock; a badly delayed owner
can make a second release report `busy`, which is truthful and safe but requires
the caller to retry. No Android runtime validation.

**Status: FIXED.**

### C. Stream subscription and generation-start ordering

**Original defect.** `completeStream` started native generation before the Dart
stream’s `onListen`. An unlistened stream could occupy the generation queue and
accumulate work with no consumer.

**Root cause.** Native start was performed eagerly at stream creation rather
than from the listener callback.

**Files and functions.** `packages/llamafu/lib/src/llamafu_base.dart`:
`completeStream` (controller with `onListen`, `onPause`, `onResume`, `onCancel`),
`_enqueueStreamStart`, `_runStreamWhenReady`, `_runStream`,
`_StreamPauseGate`; `llamafu.cpp`: `complete_stream_impl`,
`llamafu_complete_stream_ex`, `llamafu_read_stream_token`,
`llamafu_cancel_stream`.

**Exact fix.** The controller is created with `onListen`; only the first
subscriber calls `_enqueueStreamStart`. A queued start is chained behind the
previous polling loop and re-checks the generation epoch, so a cancel between
`completeStream` and subscription (or in the same turn) makes no native call.
`cancelStream()` increments the epoch, wakes a paused gate, and requests native
cancellation. `onCancel` does the same for the current epoch only. Start failure
surfaces one error. A `STREAM_BUSY` start is retried with a bounded 100 × 50 ms
wait after cancelling the winding-down predecessor; `COMPLETION_BUSY` is not
retried and does not cancel the blocking owner. The polling loop stops reading
while paused, frees every returned native string, delivers each token once,
treats completion as terminal, surfaces bounded native errors (including queue
overflow), and cleans up in `finally`.

**Regression tests.** `packages/llamafu/test/stream_start_test.dart` (19 tests):
unlistened stream makes no native start, listener receives every token once,
cancel immediately after listen prevents start, close before subscription,
cancellation during generation stops polling and closes once, startup failure,
stream-busy retry, completion-busy non-retry, rejected second listen, unlistened
stream does not block a later generation, plus allocation and release recovery
tests. `native_source_contract_test.dart` checks `onListen` deferral and that no
native start appears before `onListen`.

**Test evidence.** 19/19 passed; full package suite 116/116 in three runs.
Details in Section F.

**Remaining limitations.** The unlistened `StreamController` remains a Dart
object until it is closed or collected; it holds no native worker. The busy
retry is a bounded polling retry, not a formal queue. No device validation of
real start/cancel latency.

**Status: FIXED.**

### D. Exception-safe prompt allocation in completion

**Original defect.** The report identified incomplete `try/finally` protection
for prompt/temporary allocations when an FFI or native operation throws.

**Root cause.** Cleanup depended on the normal return path, and the native
result copy used a truncating/unsafe pattern (`strcpy`) with insufficient
zero-address checks on the Dart side.

**Files and functions.** `packages/llamafu/lib/src/llamafu_base.dart`:
`complete`; `packages/llamafu/android/src/main/cpp/llamafu.cpp`:
`llamafu_complete`.

**Exact fix.** Dart declares every pointer as nullable, allocates params/prompt/
out-result, performs the FFI call, converts the result, and frees the native
result, out-result buffer, prompt, and params in a single `finally`. The result
pointer is freed only when its address is non-zero; a zero-address `Pointer` is
not mistaken for a Dart null. Native `llamafu_complete` sets
`*out_result = nullptr` on every validation/conflict path, owns the sampler with
a `std::unique_ptr<llama_sampler, void(*)(llama_sampler*)>`, checks `malloc`,
copies with `memcpy`, and writes the terminator explicitly. No raw
`llama_sampler_free` remains on a return path.

**Regression tests.** `stream_start_test.dart`: returns text and frees exactly
one native result, an FFI exception does not poison the next completion, a null
result without an error is rejected, and complete after close makes no native
call. `native_source_contract_test.dart`: `complete cleans up allocations on
failure and success` and `blocking completion frees its sampler on every return
path`.

**Test evidence.** Included in the 19 stream/allocation tests and 116 package
tests. Details in Section F.

**Remaining limitations.** A throw from `llamafuFreeString` inside the `finally`
would abort the remaining frees; no such native behavior is known. Native
`llamafu_complete` catches `const std::exception&`, not `...`; all ordinary
allocation failures derive from `std::exception`. See Section H.

**Status: FIXED.**

### E. Compatibility fallback inconsistency

**Original defect.** `LlamafuBindings.init` required
`llamafu_free_checked_ex`, while `_releaseNative` contained a fallback for a
missing older symbol. The fallback was unreachable and misleading.

**Root cause.** The package had no stated minimum native API version, so it
retained a compatibility branch that initialization made impossible.

**Files and functions.** `packages/llamafu/lib/src/llamafu_bindings.dart`
(`LlamafuBindings.init` documentation and lookups);
`packages/llamafu/lib/src/llamafu_base.dart` (`_releaseNative`).

**Exact fix.** Backward compatibility with an older library is explicitly not
supported. The Dart package and `libllamafu` are built from the same source tree.
`llamafu_free_checked_ex`, `llamafu_complete_stream_ex`, and
`llamafu_read_stream_token` are mandatory. The unreachable missing-symbol
fallback was removed; `_releaseNative` only calls `llamafu_free_checked_ex` and
keeps ownership if the call fails. The contract is documented in
`llamafu_bindings.dart`.

**Regression tests.** `native_source_contract_test.dart`:
`release has no older-library missing-symbol fallback` (verifies the `_ex` call,
the absence of `llamafuFree(` in `_releaseNative`, the mandatory-symbol
documentation, and the `finally` cleanup). `native_release_contract_test.dart`
covers every disposition.

**Test evidence.** 14/14 source-contract tests and 14/14 release-contract tests
passed. Details in Section F.

**Remaining limitations.** An older native library without `llamafu_free_checked_ex`
now fails at initialization. This is intentional and documented, not a silent
break of a supported promise.

**Status: FIXED.**

### F. Quarantined native handle shells

**Original request.** Determine why released handle shells are retained, exactly
what remains allocated, whether growth is bounded, and whether safe reclamation
exists.

**Root cause / policy.** Deleting the `Llamafu_s` shell after release would let
the allocator reuse its address. A stale pointer or a repeated release could then
resolve to a live handle (ABA), defeating stale-pointer safety. The registry
must also answer repeated releases without dereferencing the pointer.

**Files and functions.** `handle_registry.h` (state/Quarantine documentation,
`register_handle`, `claim`, `mark`); `llamafu.cpp` (`llamafu_init`,
`llamafu_free_checked_ex`); `llamafu.h` (release policy).

**Exact fix.** No unsafe reclamation was introduced. The policy is now explicit:
the `Llamafu_s` allocation and its registry entry are retained after release.
Resources owned by the shell (model, context, LoRA adapters, samplers, CLIP
contexts, queued tokens) are freed and nulled/cleared; the shell itself remains
with non-joinable thread/mutex/atomic members and an empty stream queue. A
repeated release returns `LLAMAFU_RELEASE_ALREADY_RELEASED` without
dereferencing the pointer. A stale call after release fails the registry lease
and returns `LLAMAFU_ERROR_UNKNOWN_HANDLE`.

**Regression tests.** `native_source_contract_test.dart`:
`release delegates to the extracted registry and quarantines shells` (requires
`mark_handle(..., released)` and forbids `delete llamafu`/`free(llamafu)` in the
release body). `native_release_contract_test.dart`: repeated release is an
idempotent confirmed success; unknown handle claims no ownership.
`handle_registry_test.cpp`: repeated release and unknown-handle paths.

**Test evidence.** Host registry test passed 20/20 repeats; Dart release tests
14/14. Details in Section F.

**Remaining limitations.** The retained shell is `sizeof(Llamafu_s)` plus one map
entry per successfully initialized handle. It grows with the number of model
loads in the process, not with generations or tokens. This is acceptable for the
current app (one model at a time, few loads), but an app that churns thousands of
loads would grow without bound. No reclamation is possible without proving that
no stale pointer exists; a never-reusing allocator is equivalent complexity. The
trade-off is intentional.

**Status: FIXED** (policy documented and tested; no unsafe reclamation added).

### G. Default sampler ownership

**Original defect.** `default_sampler` was freed defensively but never assigned,
so it was dead state and its cleanup was misleading.

**Root cause.** An earlier design intended a per-handle default sampler;
completion and streaming now build local chains, leaving the field orphaned.

**Files and functions.** `llamafu.cpp` (`Llamafu_s`, constructor, release);
`llamafu.h` (`Llamafu_s` is opaque, so no ABI exposure).

**Exact fix.** The field, its initializer, and its release block were removed.
`Llamafu_s::samplers` remains for samplers created through the exported sampler
API. Completion and streaming own their chains through RAII/local scope. A source
contract test fails if `default_sampler` is reintroduced.

**Regression tests.** `native_source_contract_test.dart`:
`the removed default sampler is not silently reintroduced` (asserts the symbol
is absent from both files and that `llamafu->samplers.clear()` remains).

**Test evidence.** 14/14 source-contract tests passed. Details in Section F.

**Remaining limitations.** None identified. The struct is opaque, so removing a
private field does not change the C ABI.

**Status: FIXED.**

---

## C. F1–F22 regression audit

“Still fixed” means the 002E.4-V property is still present in the current source.
Host/Dart tests are evidence of the helper logic, not of an Android build.

| Finding | 002E.4-V status | After 002E.5 | Evidence / note |
|---|---|---|---|
| F1 release ownership and handle state machine | Verified fixed (source) | Still fixed | `handle_registry.h` states/claims; `llamafu_free_checked_ex`; host registry test; Dart release tests. Native runtime unproven. |
| F2 truthful native join/release status | Verified fixed (source) | Still fixed | 12-byte `LlamafuReleaseStatus` with independent join/release flags; Dart mapping and layout tests; host join-truth cases. |
| F3 bounded buffering and backpressure | Partially fixed | Unchanged / partially fixed | Worker ack/credit window and UTF-8 batch bounds are tested; production Dart path uses a pause gate plus the bounded native queue (4096 pieces / 1 MiB). Production has no ack window, and native overflow is not device-tested. |
| F4 Dart/native symbols and error mappings | Partially fixed — native validation blocked | Still blocked | Bindings, structs, and statuses exist; host `static_assert`s and Dart layout tests pass. No Android compile or device run. |
| F5 lifecycle-fault identity and refused start | Verified fixed | Still fixed | Lifecycle fault records `CleanupFailed`, never invents `Reaped`; refused start is `Failed`, close is `CleanupFailed`. Worker tests cover it. |
| F6 legacy release wrappers | Verified fixed (source) | Still fixed | `llamafu_free`/`llamafu_free_checked` forward to `_ex`; Dart keeps ownership; no void fallback. The void wrapper cannot report, by design. |
| F7 native worker exception safety | Verified fixed | Still fixed | The whole worker lambda is inside `try`; every path calls `finish_stream`; `finish_stream` is `noexcept`. Source contract guards the catch. |
| F8 handle leasing and release concurrency | Verified fixed (source+test) | Still fixed | `HandleLease` on every dereferencing export; claim blocks new leases; quiescence wait; host registry test. No native runtime. |
| F9 distinct join failure status | Verified fixed | Still fixed | `LLAMAFU_ERROR_JOIN_FAILED = -40`; Dart mirrors it; release-contract test asserts it is distinct from invalid parameters. |
| F10 late terminal events | Verified fixed | Still fixed | `_onClosed`/`_onCleanupFailed` guard `_fullyClosed`, `_abandoned`, `_terminated`; no late flip. Worker tests cover duplicate/late terminals. |
| F11 isolate exit ordering | Verified fixed | Still fixed | Worker waits for `CloseAck` before exit; client treats an early isolate exit as a genuine failure (no one-turn grace). Deterministic tests. |
| F12 `_finishClose` idempotence | Verified fixed | Still fixed | `_closeFinished` guard at the top of `_finishClose`; repeated close tests pass. |
| F13 `isOpen` reset | Verified fixed | Still fixed | `_opened = false` on `_onClosed`, `_onCleanupFailed`, termination, and abandonment. Tests assert terminal `isOpen` is false. |
| F14 UTF-8 byte accounting | Verified fixed | Still fixed | `utf8.encode(text).length`; multibyte and oversized-token tests pass. |
| F15 grammar deep-copy/order | Verified fixed | Still fixed | `strdup` of prompt/grammar strings plus `InferParamsDeleter`; grammar added before `add_final_sampler`; source contract guards call sites. |
| F16 undrained tokens | Verified fixed | Still fixed | `reset_stream_state_if_drained` returns false when tokens remain; `LLAMAFU_ERROR_STREAM_NOT_DRAINED = -41`; no silent drop. |
| F17 sampler ownership | Verified fixed (defensive) | Strengthened | `default_sampler` was genuinely dead and has been removed. Completion/stream chains are RAII-owned; `samplers` remains for the sampler API. Source contract prevents reintroduction. |
| F18 callback invocation contract | Verified fixed | Still fixed | `complete_stream_impl` invokes `callback(piece, user_data)` once per piece; the legacy completion callback is also invoked once. `user_data` lifetime is documented but not enforced. |
| F19 completion publication ordering | Verified fixed | Still fixed | `finish_stream` clears `stream_active` before publishing `completed` under the state mutex. Source contract asserts the order. |
| F20 open completer settlement | Verified fixed | Still fixed | `_openCompleter` is cleared in the handshake `catchError` and in `_failPendingOpen`; every terminal path settles it. |
| F21 test-only debug events | Verified fixed | Still fixed | `debugDeliverEvent` is wrapped in `assert(() { ... }())`, so it is compiled out of release builds. |
| F22 `isClosed` semantics | Verified fixed | Still fixed | `isClosed` means terminal, not success; `isCleanupFailed` distinguishes failed cleanup; no production callers rely on the old meaning. |

**Summary:** 20 of 22 findings remain fully fixed. F3 remains partially fixed for
the same reason as before (production path bounded by the native queue and pause
gate, not by the worker credit window; no device evidence). F4 remains blocked
by the missing Android toolchain and `llama.cpp` checkout. F17 is now stronger:
dead state was removed instead of defensively freed.

---

## D. Architecture assessment

### Production path (the only path shipped to the app)

```text
Llamafu.init
  -> LlamafuBindings.init (DynamicLibrary)
  -> native llamafu_init
  -> BackendLifetime.acquire -> llama_backend_init
  -> llama_model_load_from_file -> llama_init_from_model
  -> opaque Llamafu handle

Llamafu.completeStream
  -> StreamController(onListen)
  -> _enqueueStreamStart (serialized behind the previous polling loop)
  -> native llamafu_complete_stream_ex
  -> native std::thread worker
  -> llama_decode / llama_sampler_sample on the handle's context
  -> bounded per-handle token queue
  -> Dart polling llamafu_read_stream_token
  -> controller.add

Llamafu.cancelStream -> llamafu_cancel_stream -> atomic cancel request
Llamafu.close        -> llamafu_free_checked_ex -> claim/quiesce/join/free
```

The production path is direct FFI plus a native worker thread. It does not use
the Dart worker isolate.

### Test-only path

```text
LlamafuStreamClient (test import only)
  -> StreamWorker isolate
  -> _FakeBackend
  -> protocol events (Started/Tokens/Completed/Closed/CleanupFailed/Reaped)
```

`lib/src/worker/` is not exported by `lib/llamafu.dart`. `worker_test.dart` and
the client tests import it directly. The fake backend owns no native thread.

### Duplicated and non-duplicated guarantees

- Duplicated in both: generation serialization, bounded batch size, terminal
  event ordering, close/cleanup settlement, cancellation.
- Tested only in the fake worker: Dart isolate message ordering, close
  acknowledgement, `Reaped` identity, client defensive terminal handling,
  abandonment after close timeout, ack/credit window.
- Implemented only in native: handle leasing, release state machine, generation
  token, backend refcount, native token queue bound, join under
  `stream_lifecycle_mtx`, quarantine.
- Shared only by source-shape tests: the two paths are not the same
  implementation, so behavior can drift.

### Recommendation

Keep the fake worker as a separate test harness. Do **not** add a `_NativeBackend`
or migrate production inference into an isolate as part of this assignment.
There is no measured production problem (UI jank, blocked platform thread, or
FFI starvation) that justifies the migration, and the larger lifecycle surface
would be untestable on this host. The risks that remain are validation risks, not
architectural defects: the fake worker cannot prove the native path, and the
native helpers are host-tested but not device-tested.

A future production-worker integration is justified only if a measured problem
appears. If it is pursued, it should be a staged adapter that reuses
`LlamafuReleaseStatus` and `LlamafuStreamStartStatus`, plus device lifecycle
tests. That is a proposal, not implemented work.

---

## E. Native backend and CMake verification

### Backend lifetime

`backend_lifetime.h` ref-counts the process-wide llama backend. `llamafu_init`
creates a `BackendRef` guard; `acquire()` calls `llama_backend_init` only for the
first user. On successful initialization the guard is `transfer()`red to the
handle. On an initialization failure the guard releases the reference without
freeing a backend another handle may still use. `llamafu_free_checked_ex` calls
`backend_lifetime().release()` only during successful teardown (or after both
model and context are already null in the partial-teardown catch). The last
release calls `llama_backend_free`; an unmatched release is ignored.

The host test `packages/llamafu/test/native/backend_lifetime_test.cpp` covers:
first acquire initializes; second acquire reuses; releasing the old handle does
not free the replacement’s backend; only the last release frees; unmatched
release is ignored; a later load reinitializes; a throwing init leaves `refs()`
at zero and does not call the free hook. It printed `BACKEND_LIFETIME_TEST_OK`,
exit 0, and passed 20/20 repeats. It uses the exact header included by
`llamafu.cpp`; it does not link `llama.cpp`.

### CMake fallback

`packages/llamafu/android/build.gradle` passes
`-DLLAMA_CPP_DIR=<env or property or ${projectDir}/../../../llama.cpp>`, which is
`<repo>/llama.cpp`. The CMake fallback was corrected from
`.../../../../../../llama.cpp` (which resolved to `packages/llama.cpp`) to
`.../../../../../../../llama.cpp` (the repository root). The six `..` components
from `packages/llamafu/android/src/main/cpp` reach the repository root. The
`clip.h` include now relies on `${LLAMA_CPP_DIR}/tools/mtmd` added by
`include_directories`, rather than a relative path outside `LLAMA_CPP_DIR`.

Documentation caveat: `docs/BUILD_SETUP.md` still describes `llamafu/llama.cpp`
in one place while also calling the repository-root checkout a submodule. A
direct desktop CMake invocation without `-DLLAMA_CPP_DIR` now defaults to the
repository root, matching Gradle. This documentation ambiguity was not
redesigned; the build behavior was aligned to Gradle. The repository has no
`.gitmodules` and no `llama.cpp` gitlink in `HEAD`, so the documented submodule
is not actually present. Supplying the checkout is still mandatory.

No Android build was performed or claimed. The CMake file cannot be validated
without the SDK, NDK, CMake 3.22.1, Ninja, and a `llama.cpp` checkout.

---

## F. Test evidence

All results below were actually run in this session. No test was skipped.

### Dart package tests

Working directory: `packages/llamafu`

```text
flutter test test
```

| Run | Exit | Result |
|---|---|---|
| 1 | 0 | `+116: All tests passed!` |
| 2 | 0 | `+116: All tests passed!` |
| 3 | 0 | `+116: All tests passed!` |

Per-file counts from targeted runs:

| File | Tests |
|---|---|
| `test/stream_start_test.dart` | 19 |
| `test/native_release_contract_test.dart` | 14 |
| `test/native_source_contract_test.dart` | 14 |
| `test/worker_test.dart` | 65 |
| `test/llamafu_test.dart` | 4 |
| **Total** | **116** |

### Root Flutter tests

Working directory: repository root

```text
flutter test
```

| Run | Exit | Result |
|---|---|---|
| 1 | 0 | `+3: All tests passed!` |
| 2 | 0 | `+3: All tests passed!` |
| 3 | 0 | `+3: All tests passed!` |

The root test suite covers app launch/onboarding and `ChatProvider` behavior. It
does not exercise the native library.

### Analyzers

```text
flutter analyze packages/llamafu
flutter analyze
```

| Command | Exit | Errors | Warnings | Infos | Note |
|---|---|---|---|---|---|
| `flutter analyze packages/llamafu` | 1 | 0 | 0 | 235 | Exit 1 is caused by info-level lints, not errors/warnings. |
| `flutter analyze` | 1 | 0 | 0 | 261 | Same; no errors or warnings. |

The infos are pre-existing style/documentation lints (`always_specify_types`,
`public_member_api_docs`, line length, etc.) plus new test-file infos. No
analyzer error or warning was introduced.

### Limit of the root package-test command

```text
flutter test packages/llamafu/test
```

was run from the repository root. It **failed**, exit `-1`, with:

```text
Error: Couldn't resolve the package 'test' in 'package:test/test.dart'.
```

The root `.dart_tool/package_config.json` does not include the package’s `test`
dev dependency. The authoritative run is the package-local `flutter test test`
above, which resolves dependencies from `packages/llamafu/.dart_tool`. This is a
workspace tooling limitation, not a code failure. It was not hidden or counted as
a pass.

### Native host tests

Compiler: MSVC 2019 Build Tools, `cl /nologo /std:c++17 /EHsc /W4`, from
`C:\Program Files (x86)\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvars64.bat`.
Binaries were written to
`C:\Users\HP15s\AppData\Local\Temp\opencode\llamafu_host_tests`.

| Test | Build exit | Run output | Run exit | 20× repeats |
|---|---|---|---|---|
| `backend_lifetime_test.cpp` | 0 | `BACKEND_LIFETIME_TEST_OK` | 0 | 0 failures |
| `generation_gate_test.cpp` | 0 | `GENERATION_GATE_TEST_OK` | 0 | 0 failures |
| `handle_registry_test.cpp` | 0 | `HANDLE_REGISTRY_TEST_OK` | 0 | 0 failures |

The generation-gate test is the concurrency stress test: 8 threads × 200 rounds
behind a C++17 barrier, asserting exactly one successful acquire per round,
cross-thread release, and recovery after rejection. The registry test uses
controlled claims/restores and blocked waiters; its `busy` case uses a waiter
timeout deliberately shorter than an owner that never settles, so it is
deterministic rather than machine-speed dependent.

### FLUTTER/toolchain checks

```text
flutter doctor
```

- Flutter 3.44.4 stable: present.
- Visual Studio Build Tools 2019: present.
- Android toolchain: **missing** (`ANDROID_HOME` points to
  `C:\Users\HP15s\AppData\Local\Android\Sdk`, which does not exist).
- `cmake`, `ninja`, `adb`, `sdkmanager`, `ndk-build`: **missing**.
- `JAVA_HOME` exists and points to JDK `21.0.10` (Android Studio JBR).
- `llama.cpp` checkout, `packages/llamafu/llama.cpp`, and `.gitmodules`:
  **absent**.

### Skipped tests

None. No test was disabled, weakened, or bypassed to obtain a green result.

---

## G. Android toolchain plan

This is a plan only. Nothing was installed and no environment variable was
changed.

### Exact versions

| Component | Required / recommended | Source of requirement |
|---|---|---|
| Flutter | 3.44.4 stable | Current environment; Dart bundled |
| JDK | 17 or 21 | AGP 8.11.1; JDK 21.0.10 already present |
| Gradle | 8.14 | `android/gradle/wrapper/gradle-wrapper.properties` |
| Android Gradle Plugin | 8.11.1 | `android/settings.gradle` |
| Kotlin | 2.2.20 | `android/settings.gradle` |
| Android SDK Platform | 36 (app) and 35 (plugin) | `compileSdk 36`; plugin `compileSdkVersion 35` |
| Android Build Tools | Matching AGP/SDK (35.0.0/36.0.0) | SDK Manager selection |
| Android NDK | **28.2.13676358** | `android/app/build.gradle` `ndkVersion` |
| CMake | **3.22.1** | `packages/llamafu/android/build.gradle` |
| Ninja | Bundled with the SDK CMake package | Gradle CMake build |
| `llama.cpp` | A pinned checkout at `<repo>/llama.cpp` | Gradle default and CMake fallback |

The repository does not pin a `llama.cpp` commit. A commit must be chosen
deliberately for the validation run; do not use an arbitrary moving `main`.

### Mandatory vs. optional

Mandatory for native compilation: JDK, Android SDK platform/build-tools,
Android NDK 28.2.13676358, CMake 3.22.1, Ninja, Gradle wrapper access, and a
`llama.cpp` checkout.

Mandatory for device validation: a physical Android 8.0+ arm64 device (minSdk
26) or a supported emulator, plus `adb`/platform-tools.

Optional: Android Studio, a second SDK platform, extra ABIs, and GPU backends.
Those increase build time and disk use and are not needed for the smallest
validation.

### Environment variables and paths

```text
ANDROID_HOME      = <SDK root>            (or ANDROID_SDK_ROOT)
JAVA_HOME         = <JDK 17/21 root>
LLAMA_CPP_DIR     = <repo>\llama.cpp      (optional if the default path is used)
PATH              += <SDK>\platform-tools;<SDK>\cmake\<version>\bin;<SDK>\ndk\<version>
```

`android/local.properties` must contain `sdk.dir=<SDK root>` and
`flutter.sdk=<Flutter SDK>`. The current file points `sdk.dir` at the missing
path above.

### Disk and RAM

- SDK + platform + build-tools: ~2–4 GB.
- NDK 28: ~2–3 GB (compressed download plus extracted tree).
- CMake/Ninja: <1 GB.
- Gradle caches and build trees: ~3–6 GB.
- `llama.cpp` source plus CMake build for one ABI: ~2–4 GB.

Recommend at least **15–20 GB free**. Roughly 130 GB is free on `C:` here, so
disk is not the blocker.

RAM is the practical blocker. A full CMake/Clang build of `llama.cpp` plus
`ggml` and the mtmd sources can use several GB per compiler process. A 4 GB
Windows machine is likely to thrash or fail the link step. Recommend **16 GB**
and 8+ logical cores, building one ABI with `-j2` (or lower). If that hardware
is unavailable, delegate the build to CI or another machine.

### Smallest practical validation build

1. Native compile only, one ABI:
   `flutter build apk --debug --target-platform android-arm64 --split-per-abi`
   from the repository root. This still builds the app module but restricts the
   native output to arm64-v8a.
2. If a native-only check is desired, configure the plugin’s CMake project with
   the NDK toolchain and `-DLLAMA_CPP_DIR=<repo>/llama.cpp`, then build the
   `llamafu` target. This avoids packaging the APK but still compiles `llama.cpp`.
3. Device smoke test: install the arm64 debug APK, load a small model, run one
   blocking completion, one streamed completion, cancel mid-stream, then close.
   Repeat start/complete/start and release-during-generation. This is the
   minimum lifecycle validation that host tests cannot provide.

### 4 GB / CI recommendation

Do not attempt the full NDK build on the current 4 GB machine. Use a 16 GB
workstation or a CI runner with the exact NDK/CMake versions above and a pinned
`llama.cpp` checkout. The 4 GB machine remains adequate for Dart tests,
analyzers, and the host C++ helper tests already run here.

### Dependency source

The documentation claims a git submodule at the repository root, but there is no
`.gitmodules` and no `llama.cpp` gitlink in `HEAD`. Therefore the checkout is
currently an external, manually supplied dependency or must be added as a
submodule in a future repository change. No dependency source or URL was
invented here, and the build strategy was not changed.

---

## H. Remaining risks

1. **No native Android compile or device validation (highest).** None of the
   native lifecycle, ABI, thread, or memory-ordering claims has been executed on
   Android. Source inspection and host helper tests cannot substitute.
2. **No `llama.cpp` checkout.** `llama.cpp`, `packages/llamafu/llama.cpp`, and
   `.gitmodules` are absent. The documented submodule is not present in `HEAD`.
   The CMake file fails early with a clear `FATAL_ERROR`, but no build can start.
3. **No Android SDK/NDK/CMake/Ninja.** `ANDROID_HOME` is set to a missing path;
   `adb`, `sdkmanager`, `ndk-build`, `cmake`, and `ninja` are not on `PATH`.
4. **Production FFI path is not behaviorally tested.** The 65 fake-worker tests
   prove the isolate protocol, not the native `std::thread` path. The native
   helpers are host-tested in isolation; `llamafu.cpp` itself is not compiled.
5. **F3 remains partial.** The production Dart path has a pause gate and the
   native queue is bounded at 4096 pieces / 1 MiB, but there is no
   acknowledgement/credit window on the production FFI path. A paused consumer
   causes the native worker to stop with `LLAMAFU_ERROR_STREAM_QUEUE_FULL = -42`
   after delivering already-queued tokens; this overflow policy has not been
   exercised on a device.
6. **Non-inference context mutators are not gated.** `llamafu_kv_cache_clear`,
   `llamafu_state_get_data`/`set_data`/`save_file`/`load_file`,
   `llamafu_set_n_threads`, LoRA adapter application, warmup, and logits access
   can still touch the context while a generation runs. The current app does not
   call them, but the public API allows the combination. Making them return busy
   would be an API behavior decision for a later assignment.
7. **Permanent shell quarantine.** Every successfully initialized handle retains
   its `Llamafu_s` shell and registry entry for the process lifetime. This is
   bounded by model loads, not generations, and is accepted as the safest
   stale-pointer policy. A process that loads thousands of models would grow
   without bound.
8. **Legacy void release.** `llamafu_free` still cannot report retention. Legacy
   native callers that ignore the result can leak a retained handle. The Dart
   package does not use it.
9. **Callback lifetime.** `llamafu_complete_stream_ex` invokes the callback
   synchronously on the worker thread. `user_data` must remain valid until the
   generation completes; this is documented but not enforced. A caller that frees
   it early can cause a use-after-free.
10. **Non-`std::exception` throws.** `llamafu_complete` and some other entry
    points catch `const std::exception&` rather than `...`. Ordinary allocation
    failures are covered, but a non-standard throw from a caller-provided abort
    callback could still cross the `extern "C"` boundary. Low risk, not induced.
11. **CMake build hygiene.** `find_library(libllama ...)`/`find_library(libggml
    ...)` results are unused by `target_link_libraries` (which links the CMake
    targets `llama`/`ggml` directly). `cmake_minimum_required(VERSION 3.4.1)` is
    below what modern `llama.cpp` may require, even though Gradle pins 3.22.1.
    `LLAMA_BUILD_COMMON OFF` is combined with mtmd sources; this combination has
    not been compiled.
12. **Header/definition mismatch.** 47 functions declared in `llamafu.h` still
    have no definition (`llamafu_model_load`, `llamafu_init_context`,
    audio/LoRA/state helpers, etc.). They are dead declarations and were not
    given dummy bodies. A caller that resolves one will fail at link time. This is
    pre-existing and outside the 002E.5 defect list, but it is a public-header
    inconsistency.
13. **Analyzer noise.** 235 package infos and 261 root infos remain. There are no
    errors or warnings, but the info count makes `flutter analyze` exit 1.
14. **Root package-test ergonomics.** `flutter test packages/llamafu/test` from
    the root cannot resolve `package:test`; CI must run the package suite from
    `packages/llamafu` (or add a proper workspace dependency in a separate
    change).
15. **Wall-clock release timeouts.** The 5 s quiescence and 10 s waiter bounds
    are practical, not deterministic scheduling guarantees. A severely delayed
    owner can yield `BUSY`; callers must retry. This is safe but visible.
16. **Device performance/cancellation latency unknown.** Real Android scheduling,
    `std::thread` join latency, and native queue drain rates have not been
    measured.

---

## I. Final verdict

**APPROVED WITH REMAINING LIMITATIONS**

The source remediation is complete for the reported defects A–G: the per-handle
generation token serializes streaming and blocking inference; release waiters now
receive truthful outcomes with a distinct `BUSY` state; native start is deferred
until subscription; completion allocation is cleanup-safe; the unreachable legacy
release fallback is gone; quarantine is documented and tested; and dead sampler
state is removed. Those changes are backed by deterministic Dart tests, host C++
tests using the exact extracted headers, and repeated stress runs.

The approval is limited because the native library was not compiled and no
Android device ran the lifecycle. The environment lacks the Android SDK, NDK,
CMake 3.22.1, Ninja, and a `llama.cpp` checkout, and the documented submodule is
not present in the repository. F3 also remains partially fixed: the production
FFI path is bounded by the native queue and a pause gate, but it has no
acknowledgement/credit window and its overflow behavior is untested on a device.
Non-inference context mutators still require external serialization. These are
documented residual risks, not claims of production readiness.

This verdict is **not** a declaration that the inference engine is
production-ready. That requires a successful native Android build and runtime
lifecycle validation on a supported device.
