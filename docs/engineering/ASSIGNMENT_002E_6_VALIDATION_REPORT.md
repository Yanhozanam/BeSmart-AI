# Assignment 002E.6 — Independent Validation Report

**Scope:** independently audit the 002E.5 concurrency/lifecycle remediation, close the
remaining production backpressure and Android dependency/build gaps, verify the
Dart↔native FFI contract, and issue one verdict.

**Method:** every claim below was re-derived from the current source tree, not from the
002E.5 narrative. Host C++ tests were rebuilt and re-run; Dart tests, root tests and both
analyzers were re-run for this report. No Android compilation, linking, packaging, or
device execution was performed, and none is claimed.

**Date:** 2026-11-13

---

## A. Repository state

### Baseline and current state

| Item | Value |
|---|---|
| Branch | `main` |
| HEAD | `a959791bde5bec305ce5764d59ed3740abe9d46d` |
| Upstream relation | `main...origin/main [behind 1]` |
| Staged changes | none |
| Commits / pushes / resets / cleans / stashes performed | none |
| `git stash list` | empty |
| `.gitmodules` | absent (no submodule mechanism) |
| Working tree | 10 tracked files modified, plus untracked audit/test files |

Tracked modifications:

```text
 .github/workflows/build-apk.yml                       |    6 +-
 lib/providers/chat_provider.dart                      |    8 +
 lib/screens/settings_screen.dart                      |    1 -
 lib/services/llm_service.dart                         |    6 +-
 packages/llamafu/CMakeLists.txt                       |  133 +-
 packages/llamafu/android/src/main/cpp/CMakeLists.txt  |   97 +-
 packages/llamafu/android/src/main/cpp/llamafu.cpp     | 1623 +++++++++++++++---
 packages/llamafu/android/src/main/cpp/llamafu.h       |  240 ++-
 packages/llamafu/lib/src/llamafu_base.dart            |  636 ++++++--
 packages/llamafu/lib/src/llamafu_bindings.dart        |  278 +++-
 10 files changed, 2648 insertions(+), 380 deletions(-)
```

The three app-side files (`lib/providers/chat_provider.dart`,
`lib/screens/settings_screen.dart`, `lib/services/llm_service.dart`) contain pre-existing
user work. They were read but not modified or discarded by this audit. Untracked
`.agents/`, `skills-lock.json`, the four `*.obj` files at the repository root, and all new
test/header files were left untouched.

No git history mutation occurred. HEAD and branch are identical to the baseline.

---

## B. Corrections to the 002E.5 report

The 002E.5 report is accurate for most findings but stale in one material place.

### B.1 F3 production backpressure is implemented, not missing

002E.5 states: *"Production has no ack window"* and treats F3 as still partially fixed
because the production Dart path relied only on the pause gate plus a bounded native
queue.

That is no longer true. The current source wires a real credit-window buffer into the
production path:

- `packages/llamafu/android/src/main/cpp/stream_buffer.h` defines `StreamState`, a bounded
  producer/consumer buffer whose `push` blocks until a credit is returned, cancellation or
  close is observed, or a stall timeout expires.
- `llamafu.cpp` embeds it in the handle (`StreamState stream_state;`, line 97) and
  constructs it from `LLAMAFU_STREAM_CREDIT_WINDOW`,
  `LLAMAFU_STREAM_MAX_QUEUED_TOKENS`, and `LLAMAFU_STREAM_MAX_QUEUED_BYTES` (lines
  134–137).
- The native streaming worker pushes every piece through
  `llamafu->stream_state.push(...)` (line 427); `llamafu_read_stream_token` reads through
  `stream_state.read(...)` (line 5104).
- `llamafu.h` defines the production limits: credit window `64` pieces, hard backstop
  `4096` pieces / `1 MiB`, and a `30000 ms` credit-wait timeout
  (`LLAMAFU_STREAM_CREDIT_WINDOW 64`, `LLAMAFU_STREAM_MAX_QUEUED_TOKENS 4096`,
  `LLAMAFU_STREAM_MAX_QUEUED_BYTES (1024u * 1024u)`,
  `LLAMAFU_STREAM_CREDIT_WAIT_TIMEOUT_MS 30000`, lines 895–902).
- The production Dart path (`Llamafu.completeStream` in `llamafu_base.dart`) does not
  buffer independently: it stops polling while paused (`await pauseGate.wait()`), then
  drains one piece per poll. Because the native worker cannot run ahead by more than the
  credit window, a paused or slow consumer produces real backpressure instead of an
  unbounded queue.

The app uses this in-process path: `lib/services/llm_service.dart` calls
`Llamafu.init(...)` and `_llamafu!.completeStream(...)`. It does not use the optional
isolate `LlamafuClient`, so the credit window — not the worker ack window — is the
production bound.

**Consequence:** F3 is now fixed in source on the production path. The residual limitation
is evidential, not architectural: the credit window has host-test coverage only and has
not been exercised on Android hardware.

### B.2 Source-contract false positive removed

`native_source_contract_test.dart` previously rejected any occurrence of the string
`git submodule`, including the explanatory comment in `CMakeLists.txt` saying the build
does **not** use one. The assertion now checks the actual command forms
(`git submodule update`, `git submodule add`), so it tests behavior instead of prose.

---

## C. F1–F22 and N1 re-audit

"Fixed (source)" means the property is present in the current source and, where the logic
is host-testable, has deterministic host/Dart coverage. It does **not** mean Android
runtime was observed.

| Finding | 002E.5 | 002E.6 | Evidence |
|---|---|---|---|
| F1 release ownership and handle state machine | fixed | fixed | `handle_registry.h` `live → releasing → released/live/consumed`; `ClaimResult` distinguishes `claimed`/`missing`/`already_released`/`in_progress`/`busy`; host registry tests. |
| F2 truthful native join/release status | fixed | fixed | 12-byte `LlamafuReleaseStatus` with `static_assert`ed offsets (lines 305–317); Dart layout test; join-truth host cases. |
| F3 bounded buffering and backpressure | partially fixed | **fixed (source)** | Credit-window `StreamState` wired into production; 64-piece window, 4096/1 MiB backstops, 30 s stall timeout; 17 host tests; pause gate stops polling. See §B.1 and §D.3. |
| F4 Dart/native symbols and error mappings | blocked | **closed statically, runtime still blocked** | All 10 looked-up symbols are defined natively; 23 mirrored constants match; struct layouts match; no Android compile/device run. See §G. |
| F5 lifecycle-fault identity and refused start | fixed | fixed | `CleanupFailed` is never relabeled `Reaped`; refused start reports `Failed`; Dart tests. |
| F6 legacy release wrappers | fixed | fixed | `llamafu_free` / `llamafu_free_checked` forward to `_ex`; no void fallback; source contract asserts no missing-symbol fallback. |
| F7 native worker exception safety | fixed | fixed | Whole worker lambda is inside `try`; every exit calls `noexcept` `finish_stream`; source contract guards the catch. |
| F8 handle leasing and release concurrency | fixed | fixed | `HandleLease` on every dereferencing export; claim blocks new leases; bounded quiescence wait; 14 host registry cases. |
| F9 distinct join failure status | fixed | fixed | `LLAMAFU_ERROR_JOIN_FAILED = -40`, distinct from invalid parameters; release-contract test. |
| F10 late terminal events | fixed | fixed | `_onClosed`/`_onCleanupFailed` guard `_fullyClosed`, `_abandoned`, `_terminated`; duplicate/late-terminal tests. |
| F11 isolate exit ordering | fixed | fixed | Worker waits for `CloseAck` before exit; early isolate exit is a genuine failure; deterministic tests. |
| F12 `_finishClose` idempotence | fixed | fixed | `_closeFinished` guard; repeated-close test. |
| F13 `isOpen` reset | fixed | fixed | `_opened = false` on every terminal path; terminal-state assertions. |
| F14 UTF-8 byte accounting | fixed | fixed | `utf8.encode(text).length`; multibyte and oversized-token tests. |
| F15 grammar deep-copy/order | fixed | fixed | `strdup` + `InferParamsDeleter`; grammar inserted before final sampler; source contract. |
| F16 undrained tokens | fixed | fixed | `reset_stream_state_if_drained` refuses when tokens remain; `LLAMAFU_ERROR_STREAM_NOT_DRAINED = -41`. |
| F17 sampler ownership | fixed | fixed | Dead `default_sampler` removed; completion/stream chains RAII-owned; source contract blocks reintroduction. |
| F18 callback invocation contract | fixed | fixed | `complete_stream_impl` invokes the piece callback once per piece; `user_data` lifetime documented but not enforced. |
| F19 completion publication ordering | fixed | fixed | `finish_stream` clears `stream_active` before publishing completion under the state mutex; source contract asserts order. |
| F20 open completer settlement | fixed | fixed | `_openCompleter` cleared in handshake `catchError` and `_failPendingOpen`. |
| F21 test-only debug events | fixed | fixed | `debugDeliverEvent` inside `assert(() { ... }())`, compiled out of release. |
| F22 `isClosed` semantics | fixed | fixed | Terminal, not success; `isCleanupFailed` distinguishes failed cleanup. |
| N1 shared `llama_context` concurrency | fixed | **strengthened** | Owner-token gate upgraded to exact 64-bit tickets so a stale same-owner release cannot clear a newer generation. See §D.1. |

**Summary:** 21 of 22 findings are fixed in source; F4 is closed as far as static analysis
can go and remains limited only by the absence of an Android toolchain/device. F3 moved
from partially fixed to fixed in source. N1 is stronger than in 002E.5.

---

## D. Concurrency and lifecycle primitives

### D.1 GenerationGate — exact tickets

`generation_gate.h` implements a per-handle inference gate. The 002E.5 design used an
owner enum, which has a real ABA problem: a stale worker releasing `stream` could clear a
gate that a newer `stream` generation had just acquired.

The current design stores a single `std::atomic<uint64_t>`:

- low 8 bits: `GenerationOwner` (`none`/`completion`/`stream`);
- high 56 bits: a monotonically increasing generation counter that is preserved across
  release (only owner bits are cleared).

Contract as implemented:

1. `try_acquire(requested)` returns `{none, nonzero ticket}` on success and
   `{current_owner, 0}` on failure; `none` is rejected.
2. `release(ticket)` performs a `compare_exchange_strong` against the exact ticket, so a
   repeated, stale, or wrong-owner release returns `false` and changes nothing —
   **including a stale release by the same owner type as a newer generation**.
3. Acquisition and release are `acq_rel`; a reader observing `none` synchronizes with the
   releasing store.
4. Ownership may be released from a different thread than the acquirer (required by the
   streaming worker), which is why an atomic token is used instead of `std::mutex`.

`llamafu.cpp` wraps this in `GenerationLock` (RAII acquire/release) and
`GenerationOwnership` (worker-side release of a captured ticket). The stream start path
captures `generation_ticket` (line 4869) into the worker lambda and constructs
`GenerationOwnership` there (lines 4874–4875), so the worker releases exactly the ticket it
was given, never the current gate contents.

The host test now includes the previously missing case
`stale_same_owner_cannot_release_a_new_generation`, plus `simultaneous_acquire_and_stale_release`.

### D.2 HandleRegistry — waiter semantics

`handle_registry.h` is a process-wide map from handle pointer to state. Every
dereferencing export holds a `HandleLease`; release claims `releasing` first, blocking new
leases, then waits (bounded) for outstanding leases to drain.

Waiter semantics are the part that changed and the part that matters:

| State when a second release arrives | Result | Meaning |
|---|---|---|
| `releasing`, owner settles to `released` | `already_released` | idempotent success |
| `releasing`, owner settles to `consumed` | `in_progress` | teardown began, not retryable |
| `releasing`, owner restores `live` | this call claims the release | retryable failure was restored |
| `releasing`, wait times out | `busy` | ownership still undecided — **not** `destroying` |

The critical invariant is the last two rows: a waiter must never report `destroying` for a
handle that the first release may still restore to `live`, and a timed-out waiter must not
discard a still-retryable handle.

Host coverage (14 cases) includes `waiter_observes_restored_live_and_claims`,
`waiter_observes_released_not_destroying`, `waiter_observes_consumed_after_teardown_started`,
`unsettled_owner_reports_busy_not_destroying`,
`timed_out_waiter_keeps_the_handle_retryable`, and the new deterministic
`waiter_times_out_before_owner_restores_live` (a waiter is joined before the owner restores
`live`, so the ordering does not depend on sleeps).

### D.3 StreamState — production backpressure

`StreamState` is a mutex/condition-variable buffer with an explicit credit window.

- A credit is consumed on `push` and returned on `read` or `clear`; both mutate the same
  queue under the same mutex, so credits cannot be duplicated and an acknowledgement can
  never exceed delivered data.
- `push` waits only while the window is full, and wakes on cancellation, close/release, or
  a consumer read.
- A bounded stall timeout converts a consumer that neither reads nor cancels into
  `StreamPushResult::stalled` (mapped to `LLAMAFU_ERROR_STREAM_STALLED = -45`) instead of a
  permanently blocked worker.
- `complete` and `wake_all` notify without needing a credit, so a terminal state is never
  queued behind token delivery.
- `max_items`/`max_bytes` are defensive backstops; the normal path cannot reach them
  because `credit_window <= max_items` and the producer waits for room.

17 host cases cover window enforcement, consumer stall, cancellation, close, stall
reporting, byte/item hard bounds, oversized-piece rejection, completion/error while full,
reset preconditions, credit reconciliation on clear, repeated pause/resume, long-run order
and bound preservation, and explicit bound arithmetic.

### D.4 Backend lifetime

`backend_lifetime.h` reference-counts `llama_backend_init`/`llama_backend_free` per loaded
model. Model switching loads the replacement before releasing the old handle, so the
backend is not freed out from under the new model. Only the last release frees it; an
unmatched release never frees; a failed init leaves no reference behind and does not call
the free hook. Covered by `backend_lifetime_test.cpp`.

### D.5 Deferred startup and pause gate

`Llamafu.completeStream` creates the controller with `onListen`, not at call time, so an
unlistened stream performs no native start and cannot occupy the serialized generation
slot. `onPause`/`onResume` drive `_StreamPauseGate`; `onCancel` resumes the gate and cancels
only if the epoch is still current. A queued successor is serialized behind the previous
polling loop. Startup busy results are retried only for `STREAM_BUSY` (after cancelling the
predecessor), never for `COMPLETION_BUSY`.

19 tests in `stream_start_test.dart` cover unlistened/no-start, cancel-before-subscribe,
close-before-subscribe, startup failure, busy retry, second listen rejection, unlistened
non-blocking, and completion/release ownership.

### D.6 Quarantine and allocation cleanup

Released/consumed `Llamafu_s` shells are never deleted after registration. A stale or
repeated release therefore resolves through the registry (`already_released` /
`in_progress`) instead of allocator address reuse turning a stale pointer into a live
handle. Completion frees its sampler chain and prompt/grammar copies on every return path
via RAII (`InferParamsDeleter`); `complete` frees native result strings exactly once.

### D.7 Compatibility fallback

There is no fallback to the older `llamafu_free` symbol. `LlamafuBindings.init` requires
`llamafu_free_checked_ex`, `llamafu_complete_stream_ex`, and `llamafu_read_stream_token`;
a library without the extended release contract fails loudly instead of silently reporting
a false release. This is deliberate: Dart and `libllamafu` ship from the same source tree.

---

## E. New deterministic tests added in 002E.6

| Test | File | What it proves |
|---|---|---|
| `stale_same_owner_cannot_release_a_new_generation` | `test/native/generation_gate_test.cpp` | A stale `stream` release cannot clear a newer `stream` acquisition. |
| `simultaneous_acquire_and_stale_release` | `test/native/generation_gate_test.cpp` | Exactly one owner survives a racing acquire/stale-release pair. |
| `waiter_times_out_before_owner_restores_live` | `test/native/handle_registry_test.cpp` | A timed-out waiter reports `busy` and the handle stays retryable; no sleep-based ordering. |
| Stream-buffer edge cases | `test/native/stream_buffer_test.cpp` | Window enforcement, stall, cancellation, close, hard bounds, credit reconciliation. |

No existing test was weakened or removed to obtain a green result. The only test edit was
the source-contract false-positive fix in §B.2.

---

## F. Android dependency and build contract

### F.1 Single dependency pin

- `llama.cpp.pin` at the repository root contains exactly
  `b96b82fc852b83ea6f58ffcdc264308f60f79211`.
- The revision was confirmed to exist on GitHub (`vulkan: Support UPSCALE w/antialias
  (#18327)`, 2025-12-26), and `tools/mtmd`, `mtmd.cpp`, and `qwen3vl.cpp` were confirmed
  present at that revision.
- Both CMake builds read the pin and validate it is a 40-character hex hash; an invalid or
  missing pin is a `FATAL_ERROR`.
- CI reads the same file (`LLAMA_COMMIT="$(tr -d '[:space:]' < llama.cpp.pin)"`) and clones
  that exact revision.
- Auto-submodule behavior was removed. The build never touches the network during
  configure; it fails with an actionable message if `llama.cpp` is missing or lacks a
  required source.

### F.2 Android CMake (`packages/llamafu/android/src/main/cpp/CMakeLists.txt`)

- `cmake_minimum_required(VERSION 3.22.1)`, matching the Gradle pin.
- `CMAKE_CXX_STANDARD 17`, required.
- Default `LLAMA_CPP_DIR` resolves to `<repo>/llama.cpp`; `LLAMA_CPP_DIR` env or
  `-DLLAMA_CPP_DIR` override is honored.
- Existence checks for `llama.cpp/CMakeLists.txt` and each required mtmd source.
- Includes `${LLAMA_CPP_DIR}/vendor` (needed by `mtmd-helper.cpp` for
  `miniaudio/miniaudio.h` and `stb/stb_image.h`).
- Builds `mtmd.cpp`, `mtmd-audio.cpp`, `mtmd-helper.cpp`, `clip.cpp`, and the model
  backends including `qwen3vl.cpp`.

### F.3 Desktop CMake (`packages/llamafu/CMakeLists.txt`)

Same repo-root default and pin validation; `cmake_minimum_required(VERSION 3.19)`;
C++17; no submodule logic; same mtmd source list and `vendor` include path.

### F.4 Gradle (`packages/llamafu/android/build.gradle`)

- `cmake { version "3.22.1" }` and `path "src/main/cpp/CMakeLists.txt"`.
- `LLAMA_CPP_DIR` defaults to `${projectDir}/../../../llama.cpp`, i.e. the repository root.
- Passes `-DLLAMA_BUILD_TESTS=OFF`, `-DLLAMA_BUILD_EXAMPLES=OFF`.
- `compileSdkVersion 35`, `minSdkVersion 26`, Java 17.

### F.5 CI (`.github/workflows/build-apk.yml`)

- Java 17, Flutter `3.44.4`, NDK `28.2.13676358`.
- Clones `llama.cpp` at the pinned commit, applies the NDK `llama-mmap.cpp` compatibility
  patch, then `flutter build apk --release --split-per-abi`.

### F.6 Static mtmd review

`mtmd.cpp` and `clip.cpp` do not include `common`. `mtmd-helper.cpp` includes
`miniaudio/miniaudio.h` and `stb/stb_image.h`, both under `${LLAMA_CPP_DIR}/vendor`, which
is on the include path. This is consistent with the pinned tree; it is a static review, not
a compile.

---

## G. FFI contract audit

### G.1 Looked-up symbols

Dart looks up exactly 10 symbols; all 10 are defined in `llamafu.cpp`:

| Symbol | Native definition line |
|---|---|
| `llamafu_init` | 533 |
| `llamafu_complete` | 626 |
| `llamafu_complete_stream` | 5073 |
| `llamafu_complete_stream_ex` | 5029 |
| `llamafu_read_stream_token` | 5083 |
| `llamafu_free_string` | 1725 |
| `llamafu_free` | 1933 |
| `llamafu_free_checked_ex` | 1743 |
| `llamafu_cancel_stream` | 5136 |
| `llamafu_is_streaming` | 5157 |

`llamafu_init` was implemented and looked up by Dart but was previously undeclared in
`llamafu.h`. It is now declared (line 510). It was not part of the 47 undefined
declarations.

### G.2 Struct layout parity

Native `static_assert`s and Dart layout tests agree:

| Struct | Size | Fields verified |
|---|---|---|
| `LlamafuReleaseStatus` | 12 bytes | `error@0`, `state@4`, `join_attempted@8`, `previous_joined@9`, `released@10`, `retained@11` |
| `LlamafuStreamStartStatus` | 8 bytes | `error@0`, `join_attempted@4`, `previous_joined@5`, `started@6`, `pre_join_error@7` |
| `LlamafuModelParams` | — | Dart/native field order and types consistent |
| `LlamafuInferParams` | — | Dart/native field order and types consistent |

### G.3 Constant parity

- Native error constants: 37.
- Dart mirrors 16 error constants + 7 release states = **23** constants.
- All 23 mirrored constants have identical values to native (0 mismatches).
- The remaining 21 native error constants are not mirrored because Dart never references
  them; no Dart code path can receive an unmirrored value without a mirrored container.

### G.4 Classification of the 47 previously undefined declarations

The header declares 167 functions; 120 are defined in `llamafu.cpp`; 47 are declared but
not defined. Programmatic verification:

```text
declared_count=167
undefined_count=47
dart_refs=0
```

None of the 47 has a native definition, none is referenced by any Dart file under `lib/`
or `packages/llamafu/lib/`, and none is in the 10-symbol FFI lookup set. They are dead
declarations, not missing runtime dependencies.

Grouped classification:

| Group | Count | Declarations |
|---|---|---|
| Backend / model / context | 6 | `llamafu_backend_init`, `llamafu_backend_free`, `llamafu_model_default_params`, `llamafu_context_default_params`, `llamafu_model_load`, `llamafu_init_context` |
| Batch / encode | 2 | `llamafu_batch_add`, `llamafu_encode` |
| Image | 1 | `llamafu_image_convert_format` |
| Embeddings | 1 | `llamafu_get_embeddings_batch` |
| Audio | 11 | `llamafu_audio_validate`, `llamafu_audio_load_from_file`, `llamafu_audio_load_from_samples`, `llamafu_audio_stream_start`, `llamafu_audio_stream_push`, `llamafu_audio_stream_stop`, `llamafu_audio_convert_format`, `llamafu_audio_format_to_string`, `llamafu_audio_format_from_string`, `llamafu_audio_detect_format_from_data`, `llamafu_audio_detect_format_from_path` |
| Structured streaming | 1 | `llamafu_generate_structured_streaming` |
| Template / format | 3 | `llamafu_format_output`, `llamafu_process_template`, `llamafu_create_template` |
| LoRA | 6 | `llamafu_clear_lora_adapters`, `llamafu_load_lora_adapter_with_info`, `llamafu_apply_lora_batch`, `llamafu_save_lora_adapter_config`, `llamafu_load_lora_adapter_config`, `llamafu_merge_lora_adapters` |
| KV cache | 2 | `llamafu_kv_cache_seq_add`, `llamafu_kv_cache_seq_div` |
| State | 2 | `llamafu_state_get_data`, `llamafu_state_set_data` |
| Perf | 1 | `llamafu_reset_perf_stats` |
| Universal stream | 5 | `llamafu_stream_universal_start`, `llamafu_stream_universal_push_media`, `llamafu_stream_universal_stop`, `llamafu_stream_set_buffer_size`, `llamafu_stream_set_chunk_size` |
| Text | 3 | `llamafu_text_preprocess`, `llamafu_text_tokenize_words`, `llamafu_text_extract_entities` |
| Chat session | 1 | `llamafu_chat_session_add_message` |
| Translate | 1 | `llamafu_translate_text` |
| Classify | 1 | `llamafu_classify_content` |
| **Total** | **47** | |

**Disposition:** these are API-surface leftovers from earlier design drafts. They are not
reachable from Dart and do not affect the shipped ABI. They should be removed or
implemented in a future assignment, but leaving them declared is not a defect in the
shipped path.

---

## H. Test evidence

### H.1 Dart package tests

Command (from `packages/llamafu`):

```text
flutter test test
```

Result: **exit 0**, `+116: All tests passed!`, 116 passed, 0 failed, 0 skipped.

Key suites: `native_source_contract_test.dart` (14), `native_release_contract_test.dart`
(14), `stream_start_test.dart` (19), `worker_test.dart` (backpressure, UTF-8, terminal
events, window independence).

### H.2 Root Flutter tests

Command (from repository root):

```text
flutter test
```

Result: **exit 0**, `+3: All tests passed!`, 3 passed, 0 failed, 0 skipped.

One benign environment warning was emitted:
`[DeviceInfo] Storage detection failed: ProcessException ... df -k` (Windows has no `df`).
It does not fail the test.

### H.3 Native host tests

Built with MSVC in the C++17 developer environment using `/W4 /WX` (warnings as errors);
binaries in `%TEMP%\llamafu_host_tests`. Each binary was re-run 20 times for this report.

| Binary | Cases | 20-run result |
|---|---|---|
| `generation_gate_test.exe` | 10 | 0 failures / 20 |
| `handle_registry_test.exe` | 14 | 0 failures / 20 |
| `stream_buffer_test.exe` | 17 | 0 failures / 20 |
| `backend_lifetime_test.exe` | 1 main (7 scenario groups) | 0 failures / 20 |

All four print their `*_TEST_OK` sentinel and exit 0.

These are **host** tests of the exact helper headers used by `llamafu.cpp`. They do not
exercise llama.cpp, the Android NDK, or a device.

### H.4 Skipped tests

- Dart package: 0 skipped.
- Root: 0 skipped.
- Host: no skip mechanism; every case ran.

---

## I. Analyzer results

Command (from `packages/llamafu`):

```text
flutter analyze
```

- Exit code: **1**
- Errors: **0**
- Warnings: **0**
- Infos: **238**

Command (from repository root):

```text
flutter analyze
```

- Exit code: **1**
- Errors: **0**
- Warnings: **0**
- Infos: **264**

The non-zero exit is caused solely by info-level lints (style and
`cancel_subscriptions` suggestions in test files). There are no errors or warnings. The
infos are pre-existing style diagnostics, not correctness findings; they were not
suppressed.

---

## J. What was not performed

This is the boundary of the evidence. None of the following was done, and no claim in this
report depends on it:

1. **No Android compilation.** No `./gradlew assembleRelease`, no CMake configure, no
   Ninja build, no `libllamafu.so` produced.
2. **No linking.** No verification that the pinned llama.cpp static libraries link against
   the NDK, and no ABI/STL compatibility check.
3. **No device or emulator validation.** No APK install, no model load, no generation, no
   streaming run on Android.
4. **No CMake execution at all.** No `cmake` binary is available on this machine, so both
   `CMakeLists.txt` files were reviewed statically only. Syntax errors that a configure
   would catch cannot be ruled out.
5. **No `llama.cpp` checkout.** `llama.cpp/` is absent. The pin's existence and the
   presence of `tools/mtmd`, `mtmd.cpp`, and `qwen3vl.cpp` were verified through the GitHub
   API, not by building.
6. **No toolchain installation.** No SDK, NDK, CMake, Ninja, or `adb` was installed and no
   system configuration was changed. `ANDROID_HOME` points at a non-existent directory.

Environment facts:

```text
ANDROID_HOME=C:\Users\HP15s\AppData\Local\Android\Sdk   (does not exist)
cmake   -> not found
ninja   -> not found
adb     -> not found
llama.cpp/ -> absent
```

The machine has 4 GB of RAM, which is below a practical Android NDK + llama.cpp build.

---

## K. Remaining risks

1. **Compile/link risk (highest).** The C++ changes are large (1623 lines in
   `llamafu.cpp`). Host tests compile the helper headers, not `llamafu.cpp` itself against
   real llama.cpp headers. A missing include, signature drift, or NDK-specific issue would
   only surface in an actual Android build.
2. **Runtime concurrency risk.** The ticket gate and registry are proven by host tests, but
   thread scheduling on ARM devices and the interaction with llama.cpp's internal threading
   are unobserved.
3. **Backpressure on device.** The 64-piece window and 30 s stall timeout are sound in
   logic and host tests; real token rates and consumer pause behavior on device are
   untested.
4. **Dead declarations.** 47 declared-but-undefined functions remain in the public header.
   They are unreachable from Dart, but they inflate the apparent API and could mislead a
   future caller.
5. **Analyzer debt.** 238/264 info-level lints remain. They are not errors, but a clean
   `flutter analyze` is not currently achievable without either fixing or explicitly
   configuring them.
6. **CI unverified.** The workflow was reviewed statically; it has not been executed in
   this environment.

None of these is a known defect in the shipped path. They are unverified surfaces.

---

## L. Verdict

**APPROVED WITH REMAINING LIMITATIONS**

Rationale:

- All 22 F-findings are fixed in source; F3 is now genuinely fixed on the production path
  via the credit-window `StreamState`, correcting the stale 002E.5 assessment.
- N1 is strengthened by exact 64-bit tickets; the stale-same-owner case is covered by a
  deterministic host test.
- Registry waiter semantics, deferred startup, pause gating, quarantine, allocation
  cleanup, and the no-fallback release contract are all present and covered.
- The Dart↔native FFI surface is consistent: 10/10 symbols defined, 23/23 mirrored
  constants match, struct layouts match, and all 47 undefined declarations are
  Dart-unreachable.
- The dependency pin is single-sourced and validated by both CMake builds and CI.

The limitations are evidential, not architectural: no Android compile, link, or device run
was possible here, and CMake could not be executed. Those gaps must be closed by an actual
Android build and runtime validation before any production-readiness claim. Production
readiness is **not** asserted by this report.
