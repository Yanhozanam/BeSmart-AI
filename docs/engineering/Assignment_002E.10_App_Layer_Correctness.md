# Assignment 002E.10 — App-Layer Generation and Model-Lifecycle Correctness

**Repository:** `C:\Users\HP15s\OneDrive\Desktop\PocketAI`
**Baseline commit (unchanged):** `a959791` — *Fix generation state safety and model lifecycle (Phase A)*
**Scope:** Dart app layer only. No native, CMake, pin, CI, worker, screen or UI changes.
**Source of truth:** `Assignment_002E.9_Development_Audit.md` (§4 B1, B2, B3; §5 P0/P1).

---

## 1. Scope

Three audited defects were fixed, and nothing else:

- **B1 — ChatProvider double-send race (P0).** `sendMessage` acquired the
  generation slot only *after* `await _storage.addMessage(userMsg)`, so a
  second send could enter during that await, share `_generationId`, and let
  generation 1 finalize generation 2's placeholder.
- **B2 — ModelManager failed-switch recovery (P1).** `_loadModel`'s `catch`
  disposed the previously working service and installed a mock even though the
  replacement service had never been assigned. A working Lite model was
  destroyed by a failed Standard load.
- **B3 — Streaming-finalization persistence ordering (P2).** Finalization
  fired `_storage.addMessage(msg)` without `await`, `unawaited` or an error
  handler, so failures were unhandled and cancellation/clear ordering was
  unspecified.

Explicitly **not** addressed: B4, B5, B6, B7, UI/UX, native code, the pinned
llama.cpp revision, dead-API cleanup, and any general refactor.

---

## 2. Root causes

### B1 — state claimed after the first suspend point

```
_messages.add(userMsg);
await _storage.addMessage(userMsg);   // ← other send() calls run here
_state = ChatState.loading;           // ← guard becomes effective only now
```

`isGenerating` reads `_state`/`_activeMessageId`. During the storage await both
were still idle, so a second `sendMessage` passed the guard, appended a second
user message, and proceeded. `_streamResponse` then captured `_generationId`
*after* the await, so both streams observed the same generation number. When
generation 1 finished it "won" the `_generationId == generationId` check and
finalized whatever `_activeMessageId` pointed at — generation 2's placeholder —
leaving generation 1's own empty placeholder with `isStreaming: true` forever
and discarding the second answer. The native `_startQueue` serializes starts;
the corruption was entirely Dart-side.

### B2 — destructive `catch` in `_loadModel`

```
final real = RealLLMService(...);
await real.initialize();   // throws → real never assigned
_service.dispose();        // ← destroys the still-working previous service
_service = real;
...
} catch (e) {
  _service.dispose();      // ← destroys whatever was working
  _service = MockLLMService();
```

The `catch` covers path resolution, file stats, `DeviceInfo.detect()` and the
new service's `initialize()`. Because it ran unconditionally, a failed
replacement always destroyed the live service. It also overwrote a healthy
`ready` status with `error`, so `ModelManager.isReady` went false even though
the Lite model was fine a moment earlier. `reloadModel` performed the same
destruction *before* even verifying the file.

### B3 — unawaited write in `_finalizeStreamingMessage`

```
if (persist && !_disposed) {
  _storage.addMessage(msg);   // no await, no unawaited(), no catch
}
```

The generation was reported complete (`_state = idle`) before the write was
durable. An I/O failure escaped as an unhandled asynchronous error, and
`clearChat()` / `deleteMessage()` could race the in-flight write because
`cancelGeneration()` (and therefore the finalize inside it) returned
immediately.

---

## 3. Changes

### `lib/providers/chat_provider.dart`

1. **Constructor seam (test-only, production-identical defaults):**
   `ChatProvider({StorageService? storage, ModelManager? modelManager})`
   defaults to the existing singletons.
2. **`sendMessage` claims the slot synchronously:** `_state = ChatState.loading`
   and `final generationId = ++_generationId` now run **before** the first
   `await`. The user message is added and listeners notified at the same point.
   A failing user-message write resets `_state` to idle and rethrows (no stuck
   `loading`).
3. **Explicit generation identity:** the claimed id is passed to
   `_streamResponse(prompt, generationId: generationId)`. A stale id after the
   storage await returns early, and the outer `catch` only reports an error if
   the generation is still current. `_streamResponse` uses that id instead of
   re-reading `_generationId`; `editMessage` / `regenerateLastResponse` keep
   their previous behavior by inheriting the current id (`generationId ?? _generationId`).
4. **B3 ordering:** `_finalizeStreamingMessage` is now `Future<bool>` and
   `await _storage.addMessage(msg)`; listeners are notified after the write.
   The write is no longer swallowed: the exception propagates to the caller's
   existing error path.
5. **`_streamResponse`** awaits finalization before setting `ChatState.idle`.
   A finalize failure therefore reaches `sendMessage`'s `catch` →
   `_handleGenerationError` (existing user-visible error response).
6. **`cancelGeneration()` returns `Future<void>`** and awaits finalization.
   `clearChat()` and `deleteMessage()` await it, so "Stop then clear/delete" is
   ordered after the finalize write. Cancellation still always completes; a
   failing cancel-write is logged via `debugPrint` instead of becoming an
   unhandled async error (the partial text is already in memory/UI).
7. `_handleGenerationError` awaits finalization inside a `try/catch` so a
   failed partial-write cannot suppress the error response.

### `lib/services/model_manager.dart`

1. `_loadModel` builds and **initializes** the replacement first, then swaps
   (`previous = _service; _service = real; _loadedTier = tier; previous.dispose()`).
2. The `catch` no longer destroys a live model: the mock is installed only when
   `_loadedTier == null` (nothing usable is loaded). Failures of the existing
   512-context retry and the `rethrow` are unchanged.
3. Failure status: if a model is still live, status stays `ready` for the
   previously loaded tier with `errorMessage = e.toString()`; otherwise the
   pre-existing `error` status is published. The failure is observable through
   the existing `statusStream`/`ModelInfo.errorMessage` mechanism.
4. `reloadModel` no longer disposes the working service before `_loadModel`
   (same B2 class; one line pair removed, no new behavior).
5. Minimal test seam: top-level `LLMServiceFactory` typedef plus
   `_defaultLLMServiceFactory` (`RealLLMService`), an injectable
   `_createService` field, `@visibleForTesting ModelManager.forTesting(...)`
   and `@visibleForTesting loadModelForTesting(...)`. The production
   `ModelManager()` singleton and `initialize()`/`downloadModel()` paths are
   unchanged.

### `lib/services/model_service.dart`

`setTier` now reports what the manager actually holds (`_manager.info.tier`,
`isReady`, `errorMessage`) instead of forcing the requested tier. Without this,
a failed switch would still label the UI with the tier that failed to load.

### `test/app_layer_correctness_test.dart` (new)

Five deterministic regression tests (details in §4). Fake storage implements
`StorageService`; fake services implement `LLMService`; synchronization uses
`Completer` only — no sleeps, no timers, no real model files, no Hive, no
Android.

**Not changed:** screens, widgets, native C++, CMake, the pin, CI, worker code,
`MockLLMService`/`RealLLMService` production behavior (their pre-existing
uncommitted edits are preserved verbatim).

---

## 4. Tests

File: `test/app_layer_correctness_test.dart` — **5/5 passed**.

| # | Test name | Defect | Why it reproduces the real failure | Result |
|---|---|---|---|---|
| 1 | `B1 - double-send race > a second send is rejected during the first send's storage await` | B1 | The first `sendMessage` is suspended on a `Completer`-gated user-message write (real async overlap, not a call after completion). It asserts `isGenerating == true` *while suspended*, then issues a second `sendMessage` in that window. Asserts one user message, zero stream starts, then, after releasing the gate, exactly one `generateStream` call, one finalized assistant message with full content, `isStreaming == false` everywhere, `state == idle`, and one persisted assistant row. On the pre-fix code the guard was idle at that point, both sends proceeded and shared an id — the test fails. | PASS |
| 2 | `B3 - finalization persistence > the generation completes only after the finalized write lands` | B3 | Gates the finalized assistant write and waits on a `finalWriteStarted` completer. At that instant the persisted store has no assistant row and `provider.state` is still `loading`; only after releasing the gate does the send complete, persist exactly one non-streaming assistant message, and go idle. Proves finalization is not treated as complete before storage. | PASS |
| 3 | `B3 - finalization persistence > a failed finalized write is surfaced and leaves the chat idle` | B3 | Injects a one-shot `StateError('disk full')` on the finalized write. `sendMessage` completes (no unhandled error), the generated answer is kept and non-streaming, the chat is idle, and the existing error path appends and persists the user-visible "something went wrong" response. Proves the failure is observable, not swallowed. | PASS |
| 4 | `B2 - failed model switch recovery > a failed switch keeps the previous service and stays ready` | B2 | Loads a fake Lite service, then loads Standard with a service whose `initialize()` throws. Asserts the thrown error is propagated, the Lite service was **not** disposed, `isReady` is still true, `info.tier` is still lite, `info.errorMessage` contains the failure, and `generateStream` still answers from Lite (not a mock). Fails on the pre-fix code, where Lite was disposed and the mock installed. | PASS |
| 5 | `B2 - failed model switch recovery > a successful switch swaps in the new service and disposes the old` | B2 | Loads Lite then a healthy Standard; asserts Standard is live, Lite is disposed exactly once by the successful swap, `info.tier == standard`, and generation is delegated to Standard. Guards the fix against over-preserving the old service. | PASS |

The pre-existing root test named `ChatProvider ignores messages sent while generating`
was **not** used as B1 evidence: it completes the first send before acting and
never creates overlap. It was left untouched and still passes.

---

## 5. Verification

All commands run from the repository root on Windows, Dart/Flutter SDK as
installed, no Android toolchain involved.

| Check | Command | Result |
|---|---|---|
| Dart package tests | `cd packages/llamafu; flutter test` | **116 passed** (baseline 116, unchanged) |
| Root Flutter tests | `flutter test` | **8 passed** = 3 pre-existing + 5 new (baseline was 3) |
| Static analysis | `flutter analyze` | **0 errors, 0 warnings, 264 infos** (baseline 264 infos; no new issues, no regression) |
| Host C++ suites | MSVC 2019 `vcvars64.bat`, `cl /nologo /std:c++17 /EHsc` per file, built into `%TEMP%\pocketai_host_cpp` | **4/4 passed**: `BACKEND_LIFETIME_TEST_OK`, `GENERATION_GATE_TEST_OK`, `HANDLE_REGISTRY_TEST_OK`, `STREAM_BUFFER_TEST_OK` |

No C++ source was modified. Binaries and `.obj` files were produced only in the
temp directory; the four root `.obj` files in the worktree are dated 2026-11-13
and were not touched.

---

## 6. Android status

Android/native runtime validation was **not attempted** and remains blocked
(002E.8 is still `BLOCKED — CI execution unavailable`). This assignment makes
no claim about Android compilation, native linking, APK packaging, `.so`
export, installation, real-device inference, or Android runtime behavior. The
host C++ suites above are host evidence only.

---

## 7. Remaining known issues

Carried forward from `Assignment_002E.9_Development_Audit.md`, unchanged:

- **B4 (latent, P2):** `deleteModel` still disposes `_service` and installs the
  mock unconditionally, while status changes only when `_loadedTier == tier`.
  Unreachable today because every caller passes the current tier, but the
  `ready`-but-mock divergence remains.
- **B5 (P2):** `RealLLMService._tryLoad` still copies the entire model
  (0.92–3.17 GB) into the temp directory as a fallback, potentially twice due
  to the 512-context retry; the copy is never cleaned up.
- **B6 (P2):** `main.dart` still awaits `ModelManager().initialize(...)` before
  `runApp`, so the first frame waits on model loading.
- **B7 (P2, hygiene):** duplicated `ModelInfo`/`ModelStatus` types, 47
  declarations in `llamafu.h` with no definition, the unused
  `lib/src/worker/` scaffold and its 65 tests, 264 analyzer infos, and missing
  `*.obj` in `.gitignore`.

Newly observed while fixing B1/B3 (documented, **not** fixed — out of scope):

- **Edit/regenerate entry-point window:** `editMessage` and
  `regenerateLastResponse` still set `ChatState.loading` only after their
  storage awaits and inherit the current generation id. A send that slips into
  that window is the same class of race as B1. Fixing it means claiming the
  slot in those two entry points as well; deliberately deferred.
- **`reloadModel` status when the tier is absent:** after the transactional
  change, `reloadModel` still publishes `unavailable` when `_verifyModel(tier)`
  fails even if an earlier model remains live, so `isReady` can under-report a
  working service. Reachable only via the unused
  `ModelService.tryInitializeModel`.
- **Cancel-path write failure is logged, not user-visible:** if persisting the
  partial response fails specifically during cancellation, the failure is
  reported through `debugPrint` and the partial text stays in memory. Making
  that user-visible would require a chat-level error surface that does not
  exist yet.

---

## 8. Git state

- **No staging:** `git diff --cached --stat` is empty.
- **No commit:** `HEAD` is still `a959791`; no commit was created.
- **No push:** no remote operation was performed.
- **No destructive Git operations:** no reset, clean, stash, checkout or
  discard. `git stash list` is empty.
- **Pre-existing work preserved:** the 10 tracked files modified before this
  assignment (`.github/workflows/build-apk.yml`, `chat_provider.dart`,
  `settings_screen.dart`, `llm_service.dart`, `packages/llamafu/CMakeLists.txt`,
  the two Android CMake/C++ files, `llamafu.cpp`/`.h`, `llamafu_base.dart`,
  `llamafu_bindings.dart`) are untouched except for the intended
  `chat_provider.dart` additions. All untracked build-critical files
  (`llama.cpp.pin`, the four native headers, `lib/src/worker/`, the native test
  suites, `skills-lock.json`, `.agents/`, the four 2026-11-13 root `.obj`
  files, and the prior reports) are still present.
- **This assignment's footprint:**
  - modified: `lib/providers/chat_provider.dart`, `lib/services/model_manager.dart`,
    `lib/services/model_service.dart`
  - added: `test/app_layer_correctness_test.dart`, this report
