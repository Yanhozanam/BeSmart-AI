# Assignment 002E.9 — Development Continuation Audit

**Objective:** decide what engineering work can honestly continue while Android build/runtime
validation is blocked, and mark precisely what must wait for the stronger machine.

**Date:** 2026-11-17
**Method:** read-only inspection of the working tree, prior reports, native/Dart contracts, the
CI workflow and the published v29 artifact; re-execution of the available regression suites.
**Code changes made by this assignment: none.** No commit, no push, no staging, no reset, no
clean, no stash. `llama.cpp.pin` and the native architecture are untouched. `002F` is not started.

---

## 1. Current state

### 1.1 Baseline

| Item | Value |
|---|---|
| Branch | `main` |
| HEAD | `a959791bde5bec305ce5764d59ed3740abe9d46d` |
| Upstream | `origin/main` = `979730cd8b8f4c58e2c20613932f5123807394c1` (`behind 1`) |
| Staged | nothing |
| Stashes | none |
| `llama.cpp` checkout | absent locally (`git`-ignored, cloned by CI) |
| Android SDK/NDK/CMake/adb | absent locally |

The implementation is the uncommitted 002E.5–002E.8 change set: a native lifecycle rewrite
(handle leases + registry, per-handle generation gate, reference-counted backend lifetime,
credit-window stream buffer, `*_ex` start/release APIs), the matching Dart wrapper (serialized
start queue, pause gate, release state machine), and a CI build with a binary FFI-export gate.
The Flutter app layer itself is barely changed by this work set.

Measured today (this audit):

| Suite | Result |
|---|---|
| `packages/llamafu` Dart tests | **116 passed**, exit 0 |
| Root Flutter tests | **3 passed**, exit 0 |
| Host C++ suites (`test/native/*.cpp`, MSVC 19.29 `/W4`) | **4/4 passed** (`BACKEND_LIFETIME_TEST_OK`, `GENERATION_GATE_TEST_OK`, `HANDLE_REGISTRY_TEST_OK`, `STREAM_BUFFER_TEST_OK`) |
| `flutter analyze` | **0 errors, 0 warnings, 264 infos** |
| Android compile / link / APK / runtime | **not performed** (no toolchain) |

### 1.2 Working-tree classification (nothing deleted or changed)

**A. Required implementation**

| File | State | Note |
|---|---|---|
| `packages/llamafu/android/src/main/cpp/llamafu.cpp` | M | production native path |
| `packages/llamafu/android/src/main/cpp/llamafu.h` | M | public C API |
| `packages/llamafu/android/src/main/cpp/backend_lifetime.h` | untracked | build-critical header |
| `packages/llamafu/android/src/main/cpp/generation_gate.h` | untracked | build-critical header |
| `packages/llamafu/android/src/main/cpp/handle_registry.h` | untracked | build-critical header |
| `packages/llamafu/android/src/main/cpp/stream_buffer.h` | untracked | build-critical header |
| `packages/llamafu/lib/src/llamafu_base.dart` | M | Dart FFI lifecycle |
| `packages/llamafu/lib/src/llamafu_bindings.dart` | M | structs/constants/symbols |
| `lib/providers/chat_provider.dart` | M | timeout-cancel, dispose hardening |
| `lib/services/llm_service.dart` | M | close-before-load, dispose order |
| `lib/screens/settings_screen.dart` | M | removed unused l10n import |
| `packages/llamafu/lib/src/worker/*.dart` (3 files, 90 KB) | untracked | **staged, not production-wired**; fake backend only |

**B. Required tests** — `packages/llamafu/test/native/{backend_lifetime,generation_gate,handle_registry,stream_buffer}_test.cpp`,
`packages/llamafu/test/{native_release_contract,native_source_contract,stream_start,worker}_test.dart`,
root `test/widget_test.dart` (tracked, unmodified). Keep.

**C. Required dependency/configuration** — `llama.cpp.pin` (untracked, single source of truth),
`.github/workflows/build-apk.yml` (M), `packages/llamafu/CMakeLists.txt` (M),
`packages/llamafu/android/src/main/cpp/CMakeLists.txt` (M). Keep.

**D. Generated artifacts** — `backend_lifetime_test.obj`, `generation_gate_test.obj`,
`handle_registry_test.obj`, `stream_buffer_test.obj` (repo root, dated 2026-11-13). Pure MSVC
build output; `*.obj` is **not** in `.gitignore`. Safe to delete later, not now.

**E. Documentation / tooling (not code)** — `ASSIGNMENT_002E_5/6`, `Assignment_002E.7/8` reports,
`.agents/`, `skills-lock.json`. Keep; unrelated to the build.

**Commit prerequisite:** a CI build of this tree fails at CMake/compile unless `llama.cpp.pin`
and the four new native headers are included in the pushed commit — all are untracked. CI does
not run the Dart tests, but the new test files are part of the evidence set and should be
committed with the code they cover.

---

## 2. Proven

Only claims with an executed test or a mechanical check are listed. "Proven" here always means
*proven at the stated level*, never "proven on Android".

| # | Claim | Evidence | Scope limit |
|---|---|---|---|
| P1 | The native helper state machines behave as designed, including under real concurrent host threads | 4 MSVC-built suites, exit 0, re-run today; 3 suites spawn `std::thread` (`generation_gate`, `handle_registry`, `stream_buffer`), the lifetime suite is sequential | helper headers only; `llamafu.cpp` is never compiled |
| P2 | Every exported native function that takes a `Llamafu` acquires a lease before dereferencing, except the release family (which claims the release instead) | mechanical scan with brace-counted bodies: 116 definitions take `Llamafu`; only 4 lack an inline `HandleLease` — `llamafu_free_checked_ex` (claims the release, by design), `llamafu_free_checked` and `llamafu_free` (forwarders), `llamafu_complete_stream` (forwarder to `_ex`); none of the 3 forwarders dereferences the handle. Plus the source-contract test | source-level; runtime unobserved |
| P3 | The stream start path refuses a second generation with `STREAM_BUSY` **before** any blocking join, clears `stream_active` before publishing completion, and deep-copies prompt/grammar strings | `llamafu.cpp:4776-4806`, `:4862-4890`, `:412-415`; source-contract tests | source-level |
| P4 | Cancellation never joins; it sets a flag and wakes a producer blocked on a credit | `llamafu.cpp:5136-5155`, `stream_buffer.h` `wake_all` | source-level |
| P5 | All 25 Dart constants that mirror native values equal the header values | scripted comparison, 25/25 match, 0 mismatches | source-level equality only |
| P6 | All 10 symbols `LlamafuBindings.init` looks up are declared in the header and defined in `llamafu.cpp` | scripted check + manual read of `llamafu_bindings.dart:366-407` | no `.so` with these 10 exists yet |
| P7 | The Dart release contract never drops ownership without a confirmed native release; retained/busy are retryable, consumed/unknown are not | 14 `native_release_contract_test.dart` cases + `llamafu_base.dart:505-614` | tested against a fake API, not a real library |
| P8 | Stream start is deferred until first listen, serialized across generations, and cancelled generations make no native start | 19 `stream_start_test.dart` cases | fake native API |
| P9 | The pin is real and contains every source the build needs (`mtmd.cpp`, `mtmd-audio.cpp`, `mtmd-helper.cpp`, `clip.cpp`, `models/qwen3vl.cpp`, `include/llama.h`) | live GitHub API query at `b96b82f`; all six present with non-zero size | presence, not compilability |
| P10 | The Dart and C views of the parameters struct agree field-for-field, including `@Float`/`@Uint8`/`@Bool` widths | header `llamafu.h:142-174` vs `llamafu_bindings.dart:56-110` | by inspection; no `sizeof` cross-check |
| P11 | Current app/package code is analyzer-clean at error and warning level | `flutter analyze`: 0 errors, 0 warnings | 264 infos remain |

### 2.1 What the regression suites do **not** cover

- `worker_test.dart` (65 of 116 tests) exercises `stream_worker.dart`, which is explicitly a
  **fake backend the production app never uses** (`stream_worker.dart:6-11`; imported only by
  `worker_test.dart`, not exported by `llamafu.dart`). These 65 tests are scaffolding evidence,
  not production validation.
- The root app layer has 3 tests, one of which is misnamed (see §4 B1).
- No test compiles `llamafu.cpp`, and no test opens a real model.

---

## 3. Unproven

Everything below is honest uncertainty, not a defect claim.

### 3.1 Cannot be answered without Android (`WAIT FOR STRONGER MACHINE`)

1. Actual Android NDK/CMake configuration of `llamafu.cpp` against the pinned `llama.cpp`.
2. Actual compilation of the 1,600+ changed native lines (includes, signatures, warning-as-error
   policy, `mtmd`/`clip` linkage).
3. Actual linking into `libllamafu.so` for `arm64-v8a` and `x86_64`.
4. Actual exports in a `.so` built from **this** tree (the 10 required names in `.dynsym`).
5. APK packaging and installability on a device/emulator.
6. Loading `libllamafu.so` through `DynamicLibrary.open` on Android (page alignment, 16 KB
   pages, symbol visibility, packaging path).
7. Loading a real 0.92 GB / 3.17 GB GGUF, including `mmproj` behaviour.
8. Real tokenization and prompt-template correctness for Gemma 3 / Qwen (the `<bos>`,
   `<start_of_turn>` and `<|im_start|>` strings in `chat_provider.dart:129-160` are unvalidated).
9. Streaming token cadence, and therefore the real value of the 64-piece credit window.
10. Cancellation latency during real decode, and whether the worker observes it promptly.
11. Backpressure under real Android scheduling, including the 30 s
    `LLAMAFU_STREAM_CREDIT_WAIT_TIMEOUT_MS` stall path.
12. Repeated generation/repeated load behaviour with real memory fragmentation.
13. Release during an active generation, and `llamafu_free_checked_ex` join/quiesce timing.
14. Memory/CPU/thermal behaviour on low-end phones (peak RSS, KV-cache size, model mmap).
15. Device/ABI-specific behaviour (NEON, thread affinity, 32-bit-only devices are unsupported).
16. Whether the 30 s stall or the 120 s Dart timeout fires first on a slow phone.

### 3.2 Also unproven, but not Android-specific

17. That `flutter build apk` picks up all four helper headers and both CMake files as expected
    (only readable statically until a build runs).
18. That the new CI symbol gate executes correctly under GitHub's `bash` (it is statically
    valid and was locally exercised against real v29 binaries, but never in CI).
19. That the "118 title/level" UI copy and model-tier guidance match actual device capability.

---

## 4. Remaining bugs

Only defects that can be demonstrated from source today. None were fixed.

### B1 — Double-send race orphans the first stream and silently drops the second answer — **P0**

`lib/providers/chat_provider.dart:50-65`

```dart
if (isGenerating) return;          // 52  guard reads state
...
_messages.add(userMsg);
await _storage.addMessage(userMsg); // 64  async gap, state still idle
_state = ChatState.loading;        // 65  guard becomes effective only here
```

During the `await` on Hive, `isGenerating` is still false, so a second `sendMessage` passes the
guard. Both calls then reach `_streamResponse`, which captures the **same** `_generationId`
(`:324`) and overwrites the shared `_activeMessageId` / `_activeBuffer` / `_activeCompleter`
(`:326-330`). Because `Llamafu.completeStream` serializes starts through `_startQueue`
(`llamafu_base.dart:292-307`), the two native generations do **not** overlap — they are queued.
The corruption is on the Dart side:

1. Generation 1 finishes first and calls `_finalizeStreamingMessage`, which operates on the
   *shared* fields it no longer owns: `_activeMessageId` is now message 2, `_activeBuffer` is
   buffer 2 (still empty). Empty content means the placeholder for message 2 is **removed**,
   and message 1 is never finalized. It keeps `isStreaming: true` forever
   (`message_bubble.dart:181` renders a permanent `…` cursor) and `_recentHistory` (`:152`)
   silently excludes it from every future prompt.
2. Generation 2 then starts, but its target message no longer exists
   (`_messages.indexWhere` returns `-1`), so all of its tokens are discarded; the second user
   message ends with no answer.
3. Generation 1 also sets `_state = idle` while generation 2 is still running, so the UI stops
   showing a generating state and re-enables input — a third send can now interleave freely.
4. The repo test entitled "ChatProvider ignores messages sent while generating"
   (`test/widget_test.dart:84-97`) sends one message and then clears the chat; it never performs
   a concurrent send, so it does not cover this.

Reachability: the keyboard submit path is never disabled (`chat_screen.dart:690`
`onSubmitted: (_) => _onSend()`), and the send button is disabled only after the state change
(`:724`). Two quick Enters/taps inside the storage-write window are enough; the same window
exists in `editMessage` and `regenerateLastResponse`, which set `loading` after their awaits.

### B2 — A failed model load disposes the healthy live service — **P1**

`lib/services/model_manager.dart:282-295`

```dart
await real.initialize();
_service.dispose();        // correct: new model is live before the old is released
_service = real;
...
} catch (e) {
  _service.dispose();      // 294  disposes whatever was working before
  _service = MockLLMService();
```

`real` never became `_service` if `initialize()` threw, so the catch destroys the **previous**
working model and replaces it with the mock. The catch also covers path resolution, file stats
and `DeviceInfo.detect()`, so it fires for failures unrelated to the new model. Reached through
`initialize()` → `_loadModel()` from `setTier()` (`model_service.dart:88-92`, wired to the
settings tier tap at `settings_screen.dart:495`): switching from a working Lite model to a
Standard model that is present but fails to load (corrupt file, OOM, unsupported arch) leaves the
app on mock output with an error state, even though Lite was fine a moment earlier.
`reloadModel` (`:330-333`) has the same shape and is worse: it disposes before it even verifies.
(`reloadModel`/`tryInitializeModel` are currently unused, but `initialize` is not.)

### B3 — `_finalizeStreamingMessage` persists without awaiting — **P2**

`lib/providers/chat_provider.dart:433-435` fires `_storage.addMessage(msg)` with no `await`,
no `unawaited(...)` and no error handler.

- An I/O failure becomes an unhandled asynchronous error instead of a handled one.
- `clearChat()` (`:192-200`) awaits `clearMessages()` but never the in-flight `addMessage`, so
  the "Stop → clear" and "Stop → kill app" durability paths are unspecified. (Hive serializes
  box writes in call order, so the usual cancel-then-clear path still ends empty; the risk is
  swallowed errors and losing the partial reply the UI already displayed, not a guaranteed
  resurrection.)
- `cancelGeneration()` and `_handleGenerationError()` return before the message is durable.

### B4 — `deleteModel` disposes the live service before deciding whether it applies — **P2, latent**

`lib/services/model_manager.dart:349-373`: `_service.dispose()` + `_service = MockLLMService()`
run unconditionally, but the status is changed only when `_loadedTier == tier`. If those ever
diverge, `_info.status` stays `ready` while `_service` answers with canned mock text — silent
fake output labelled as model output. Every current caller passes the loaded/current tier
(`model_service.dart:120-121`, `settings_screen.dart:543`), so this is not reachable today. Also
note `_onDeleteModel(tier, provider)` ignores its `tier` argument and deletes `currentTier`.

### B5 — Load fallback copies the entire model into the cache directory — **P2**

`lib/services/llm_service.dart:86-131`. Any `Llamafu.init` error triggers
`originalFile.copy('${tempDir.path}/model.gguf')` — 0.92 GB or 3.17 GB — then retries from
there, and `_loadModel` may repeat the whole attempt with `contextSize = 512`
(`model_manager.dart:297-303`), so up to two full copies. On a storage-tight phone this turns a
diagnosable load failure into a slow, disk-filling failure, and the error surfaced is
`"Model load failed: <real> (fallback error: <copy failure>)"`. If the original failure was OOM,
the second handle will also OOM. The copy is never cleaned up.

### B6 — Startup blocks the first frame on model load — **P2**

`lib/main.dart:36-38` awaits `ModelManager().initialize(...)` before `runApp`. Nothing is
rendered until a 0.92–3.17 GB model has finished loading; the user sees only the OS splash with
no progress. Measurable only on a device, but the structure is visible in source.

### B7 — Duplicated state types and dead API surface — **P2 (hygiene, not behaviour)**

- `ModelInfo`/`ModelStatus` exist twice (`model_manager.dart:11-44`, `model_service.dart:6-41`);
  `settings_screen.dart:9` imports one and hides the other's status enum.
- **47** functions are declared in `llamafu.h` with no definition in `llamafu.cpp` (verified
  today; unchanged from 002E.6). None is reachable from Dart, but the header advertises them.
- `lib/src/worker/*` (3 files, ~90 KB) plus its 65 tests are a fake-backend scaffold that no
  production code imports.

---

## 5. Safe work before the stronger machine

Ranking is by provable user impact and by whether it can be finished and regression-tested
without Android. Effort is for the future assignment, not work done here.

### P0 — must fix

| ID | Work | Why now | Effort |
|---|---|---|---|
| B1 | Make `sendMessage` re-entrancy-proof: reserve the generation slot **before** the first `await` (set `_state`/a `_sendInFlight` flag synchronously), and add a regression test that a second send during the async gap is rejected and starts no second generation | It is the only defect that can permanently corrupt the visible conversation and silently discard an answer | S |

### P1 — important

| ID | Work | Why now | Effort |
|---|---|---|---|
| B2 | Make model switching transactional in `_loadModel` and `reloadModel`: construct and initialize the new service first, swap, then dispose the old; on failure keep the previous service and status | A failed tier switch currently destroys a working model | S |
| Tests | App-layer tests for `ChatProvider`/`ModelManager`: cancel keeps partial text, timeout cancels native, double send rejected, failed switch keeps previous service, delete clears status | These are the untested seams; they need no Android | M |
| B3 | Await (or explicitly `unawaited` + handle) the finalize write so Stop/clear cancellation is ordered and errors are visible | Cheap; removes an unhandled-error class | S |

### P2 — useful

| ID | Work | Why | Effort |
|---|---|---|---|
| B4 | Make `deleteModel` transactional and tier-correct (`_service`/status updated only for the deleted tier); pass the real tier from `ModelService.deleteModel` | Removes a latent `ready`-but-mock state | S |
| B5 | Decide the load-fallback policy: drop the full-file copy, or restrict it to path-illegal errors and clean the copy up; propagate the original error | Avoids 2× model-size I/O on failing devices; needs a product decision | M |
| B6 | Move model loading after `runApp` (or render a loading screen) so the first frame is not blocked | Startup UX; timing must be measured on device | M |
| B7a | Delete or explicitly mark the 47 undefined header declarations; add `static_assert` for the structs Dart mirrors (`sizeof`/`offsetof`) so a future CI build fails on drift | Keeps the public API honest; the assertions become real evidence at the next build | M |
| B7b | Document `lib/src/worker/` as an experimental scaffold (or remove it and its 65 tests) so test counts stop implying production coverage | Reporting honesty | S |
| B7c | Add `*.obj` to `.gitignore`; delete the 4 root `.obj` files | Repo hygiene | XS |
| B7d | Triage the 264 analyzer infos (they are all `info`) — only the app-layer ones, not the test-style ones | Reduces noise before real work resumes | M |

### WAIT — requires Android/device validation

| ID | Work |
|---|---|
| W1 | Any claim that `llamafu.cpp` compiles/links against the pin |
| W2 | Any claim about exported symbols in a `.so` built from this tree |
| W3 | Credit-window tuning, poll interval (10 ms), busy-retry budget (100 × 50 ms), 30 s stall, 120 s Dart timeout |
| W4 | Memory/thermal thresholds, context size for Lite/Standard, thread count |
| W5 | Prompt templates and tokenizer special-token behaviour per model |
| W6 | Startup/load-time measurement (B6) and background/foreground behaviour |
| W7 | Release-during-generation, join/quiesce timing, handle quarantine behaviour |
| W8 | Performance work of any kind |

Explicitly **not** proposed: native re-architecture, `llama.cpp.pin` changes, model changes,
emulator runtime work (002E.8 Phase 6 defers it until a real APK build succeeds).

---

## 6. Next implementation assignment

**Exactly one: `002E.10 — App-layer generation and model-lifecycle correctness`.**

Implement B1, B2 and B3 only, with tests, on the Dart side. No native, CMake, pin, CI or worker
scaffold changes.

Deliverables:

1. `ChatProvider.sendMessage` reserves the generation slot synchronously (before
   `_storage.addMessage`), so a second send in the async gap is rejected. The `_state`/guard
   ordering must be covered by a test that pumps a second send while the storage write is
   pending.
2. `ModelManager._loadModel`/`reloadModel` swap only after the new service reports success; a
   failed switch leaves the previously loaded service and its `ready` status intact. A test with
   an injected failing `LLMService` proves the old service is not disposed.
3. `_finalizeStreamingMessage` persistence is awaited by its callers (or explicitly
   `unawaited` with error capture), and `clearChat`/`cancelGeneration` have defined ordering.
4. A minimal test seam (constructor-injected `LLMService` factory and/or `StorageService`) added
   **only** to make 1–3 testable; production wiring unchanged.
5. Rename or replace the misleading `widget_test.dart` case so the name matches what it asserts.

Acceptance: all existing 116 package + 3 root tests still pass, the new tests fail on the
current code and pass after the fix, `flutter analyze` stays at 0 errors/0 warnings, and the
report states explicitly that no Android validation was performed.

Out of scope (deliberately): B5 fallback policy, B6 startup re-ordering, B7 header/dead-code
cleanup, and every `WAIT` item.

---

## 7. Stronger-machine validation plan

Prerequisites: Android SDK + NDK `28.2.13676358`, CMake `3.22.1`, JDK 17, Flutter `3.44.4`,
≥ 16 GB RAM, ≥ 20 GB free disk, a physical arm64 device plus one emulator. Record every command
and exit code; a step is only "pass" with its artifact.

| # | Step | Command / action | Evidence to capture |
|---|---|---|---|
| 1 | Environment verification | `flutter doctor -v`, `sdkmanager --list_installed`, `cmake --version`, `java -version`, `adb devices` | versions, device ABI/API, free RAM/disk |
| 2 | Checkout at exact pin | `git clone … && git fetch --depth 1 origin $(cat llama.cpp.pin) && git checkout FETCH_HEAD && git rev-parse HEAD` | commit must equal `b96b82fc852b83ea6f58ffcdc264308f60f79211`; confirm the 5 mtmd sources exist |
| 3 | Android CMake configure | `flutter build apk --release --split-per-abi -v` (capture the CMake command line) | `-DLLAMA_CPP_DIR`, CMake version, NDK version, ABI list |
| 4 | Native compilation | same run; capture `llamafu.cpp` compile lines | 0 errors; warnings recorded verbatim |
| 5 | Native linking | same run | 2 `libllamafu.so` paths produced |
| 6 | `.so` symbol inspection | the CI gate, or `llvm-readelf --dyn-syms --wide` | all 10 names `GLOBAL`/`DEFAULT`/non-`UND`; per-ABI size + SHA-256 |
| 7 | APK build | `flutter build apk --release --split-per-abi` | both APK paths + hashes; confirm `lib/*/libllamafu.so` inside each |
| 8 | APK install | `adb install -r …arm64…apk` | install result, launch result, `logcat` crash filter |
| 9 | Model loading | first launch → download/select Lite, then Standard | time to ready, peak RSS (`dumpsys meminfo`), no OOM, `llama_model_load` log lines |
| 10 | Normal generation (non-streaming) | one short prompt via the streaming UI and one via `llamafu_complete` if reachable | coherent output, no artefacts, tokens/s |
| 11 | Streaming | 5 prompts of increasing length | first-token latency, tokens/s, UI updates, no dropped/duplicated tokens |
| 12 | Cancellation | cancel at ~10%, ~50%, ~90% | stop within ~1 s, partial text kept once, no stuck cursor, next send works |
| 13 | Repeated generation | 10 back-to-back sends per tier | no drift in latency/RSS; no `STREAM_BUSY` escapes to the UI |
| 14 | Concurrency rejection | double-Enter, send during load, switch tier mid-generation | no orphaned `isStreaming` bubble, no crash, one generation at a time |
| 15 | Backpressure | pause the stream consumer (or drive a slow reader) past 64 pieces; also pause > 30 s | producer blocks, then `STREAM_STALLED` is surfaced truthfully; no unbounded growth |
| 16 | Close/reopen | leave chat, delete model, re-download, switch tier | handle released (`retryRelease` not needed), memory returned, no double free |
| 17 | Failure/recovery | rename/truncate a model file; load; restore | clear error, no mock-labelled-as-real output, recovery without restart |
| 18 | Memory/CPU observation | `dumpsys meminfo`, `top -H`, 15-minute session, `logcat` | peak RSS, thermal state, GC/thread counts, any native abort or `SIGSEGV` |

At step 3 the **first meaningful failure** decides the class (dependency / NDK-CMake / API
mismatch / compile / link / export / Gradle / workflow) — fix infrastructure only, and only
source defects that the build actually demonstrates.

---

## Appendix A — Assumption stress test (Phase 5)

| Assumption | Classification | Justification |
|---|---|---|
| "Host tests passing means native Android is probably fine." | **CONTRADICTED** | The 4 host suites compile only `backend_lifetime.h`, `generation_gate.h`, `handle_registry.h`, `stream_buffer.h`. `llamafu.cpp` has never been compiled against real `llama.cpp` headers. The 65 worker tests run a fake backend the app does not use. |
| "The CI workflow is fine because it worked in November." | **CONTRADICTED** for this tree / **SUPPORTED** for the toolchain path | Run 29 (`979730c`, 2026-11-05) succeeded, but on pre-002E.5 code; the artifact it published exports 140 `llamafu_*` symbols and **lacks** `llamafu_complete_stream_ex` and `llamafu_free_checked_ex`. The new gate has never executed. |
| "The current FFI ABI is correct." | **SUPPORTED BUT NOT PROVEN** | 25/25 constants match; the 10 looked-up symbols exist in source; `@Float`/`@Uint8`/`@Bool` widths match the header field types; `LlamafuReleaseStatus` is asserted at 12 bytes with fixed offsets. Missing: a compiled cross-check (`static_assert` of `sizeof`/`offsetof`), a real `.so` built from this tree, and any Android call. |
| "The credit window works correctly on Android." | **SUPPORTED BUT NOT PROVEN** | The `StreamState` semantics are host-tested and the production wiring is source-verified (`push_stream_token` → `stream_state.push`). Real token rates, Android thread scheduling and the 30 s stall path are unobserved. |
| "Current memory usage is acceptable on low-end phones." | **UNKNOWN** | No measurement anywhere. Only known: 0.92 GB / 3.17 GB model files, plus KV cache, mtmd, and a possible full model copy in cache (B5). |
| "The model lifecycle is production-safe." | **CONTRADICTED** | B1 (double-send race), B2 (failed switch destroys the working model), B3 (unawaited persistence), B4 (latent `ready`-but-mock), B6 (first frame blocked on load) are all visible in source. |
| "All 002E.5–002E.6 findings are closed." | **CONTRADICTED** | F3's native credit window is implemented and host-tested (was open), but there is still no Android proof, the 47 undefined header declarations remain, the worker isolate is still a fake backend, and no device validation exists. |
| "The release/lease design prevents use-after-free." | **SUPPORTED BUT NOT PROVEN** | The registry state machine, quarantine and lease-before-dereference invariant are host-tested and source-checked; no ARM/NDK execution. |
| "The 116 Dart tests are meaningful coverage." | **CONTRADICTED (in part)** | 65/116 target a production-unused fake worker; 14 are source-text guards; the entire app layer (chat, model switching, storage ordering) has 3 tests, one of them misnamed. |
| "The pinned dependency is reproducible." | **PROVEN (presence) / UNPROVEN (build)** | The pin resolves and contains every required source; the CI step now asserts `HEAD == pin` and the required files. No build has consumed it for this tree. |

---

## Appendix B — Test coverage map

| Area | Tests | Verdict |
|---|---|---|
| `backend_lifetime.h` | 1 host C++ suite | good for the header |
| `generation_gate.h` | 1 host C++ suite | good for the header |
| `handle_registry.h` | 1 host C++ suite | good for the header |
| `stream_buffer.h` | 1 host C++ suite | good for the header |
| Dart FFI wrapper (`llamafu_base.dart`) | 19 stream-start + 14 release + 4 trivial smoke | good against a fake API |
| Source-shape invariants | 14 grep-style tests | useful guard, not execution |
| `stream_worker.dart` scaffold | 65 tests | real tests, but for unused code |
| `ChatProvider` | 3 root tests, 1 misnamed | **gap** |
| `ModelManager` / `ModelService` | 0 | **gap** |
| `StorageService` ordering | 0 | **gap** |
| Native `llamafu.cpp` integrated path | 0 (cannot compile here) | **WAIT** |
| Android runtime | 0 | **WAIT** |

---

## Verdict

**Current verdict: development can continue safely, but only on the Dart app layer.**
The native work set is source-verified and host-tested, and the CI build contract is stricter
than it was, yet **no Android compilation, linking, artifact or runtime result exists for this
tree**. The audit therefore treats every Android claim as unproven and does not propose
native, performance or model work as the next assignment.

**Highest-priority remaining issue:** the blocking one is that the current tree has never been
built or run on Android (002E.8 remains `BLOCKED — CI execution unavailable`). The
highest-priority *actionable* defect is **B1**, the `ChatProvider` double-send race, which
leaves a permanently streaming message, silently discards the second answer, and lets further
sends interleave.

**Recommended next assignment (exactly one):** `002E.10 — App-layer generation and
model-lifecycle correctness` — fix B1, B2 and B3 with app-layer regression tests, no Android
dependency (see §6).

**Must wait for Android validation:** compiling/linking `llamafu.cpp`, exports in a fresh `.so`,
APK packaging/installation, library load, model load, real inference, streaming cadence,
cancellation latency, repeated generation, memory/CPU/thermal behaviour, backpressure and the
30 s stall under real scheduling, release-during-generation, prompt/tokenizer behaviour, and
any tuning derived from them.
