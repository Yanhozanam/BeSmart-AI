# Assignment 002E.8 — CI Android Build and Native Artifact Validation

**Objective:** use the existing GitHub Actions workflow as the validation environment for the
real Android native stack (`llama.cpp.pin` → CMake → `llamafu.cpp` → `libllamafu.so` → FFI
exports → APK), and make CI fail if the shipped library lacks a required FFI export.

**Date:** 2026-11-16
**Method:** repository/CI inspection, static contract verification, real-binary forensics of
the most recent published CI artifact, a locally exercised copy of the new symbol gate, and
the existing regression suites. A new CI run was **not** triggered; see §C and §I.

---

## A. Baseline

Recorded before any change.

| Item | Value |
|---|---|
| Branch | `main` |
| HEAD | `a959791bde5bec305ce5764d59ed3740abe9d46d` |
| Upstream | `origin/main` = `979730cd8b8f4c58e2c20613932f5123807394c1`; `main...origin/main [behind 1]` |
| Staged changes | none |
| `git stash list` | empty |
| Commits / pushes / resets / cleans / stashes | none performed |

Tracked modifications (pre-existing, preserved):

```text
 .github/workflows/build-apk.yml
 lib/providers/chat_provider.dart
 lib/screens/settings_screen.dart
 lib/services/llm_service.dart
 packages/llamafu/CMakeLists.txt
 packages/llamafu/android/src/main/cpp/CMakeLists.txt
 packages/llamafu/android/src/main/cpp/llamafu.cpp
 packages/llamafu/android/src/main/cpp/llamafu.h
 packages/llamafu/lib/src/llamafu_base.dart
 packages/llamafu/lib/src/llamafu_bindings.dart
```

Untracked, build-critical (not ignored — `git check-ignore` confirms):

```text
 llama.cpp.pin
 packages/llamafu/android/src/main/cpp/{backend_lifetime,generation_gate,handle_registry,stream_buffer}.h
 packages/llamafu/lib/src/worker/{stream_client,stream_protocol,stream_worker}.dart
 packages/llamafu/test/{worker,stream_start,native_source_contract,native_release_contract}_test.dart
 packages/llamafu/test/native/*.cpp  (4 host suites)
```

`llamafu.cpp` includes all four new headers at lines 3–6, so a CI build of this change set
requires those files to be present in the pushed commit.

---

## B. CI contract

The workflow is `.github/workflows/build-apk.yml`, job `build`, `runs-on: ubuntu-latest`.

| Component | Required | CI configuration | Assessment |
|---|---|---|---|
| Flutter | 3.44.4 stable | `subosito/flutter-action@v2`, `flutter-version: "3.44.4"`, `channel: stable`, `cache: true` | Exact pin |
| Java | 17 | `actions/setup-java@v4`, temurin 17 | Exact pin |
| Android SDK | compileSdk 36 (app) / 35 (plugin), targetSdk 36, minSdk 26 | Runner-provided SDK; no explicit platform install | Present on `ubuntu-latest`; not version-pinned in the workflow |
| Build tools | AGP 8.11.1 default | AGP `8.11.1`, Kotlin `2.2.20` (`android/settings.gradle`) | Resolved by AGP |
| NDK | 28.2.13676358 | Installed explicitly via `sdkmanager "ndk;28.2.13676358"` | Exact pin |
| CMake | 3.22.1 | Declared in `packages/llamafu/android/build.gradle` (`externalNativeBuild.cmake.version "3.22.1"`); **not** installed by an explicit workflow step | AGP/SDK auto-provisions it; run 29 succeeded without an explicit step |
| Ninja | bundled with SDK CMake | supplied with the CMake package | OK |
| ABI | `arm64-v8a`, `x86_64` | `flutter build apk --release --split-per-abi` | Two APKs (confirmed by release v29 assets) |
| `llama.cpp` revision | `b96b82fc852b83ea6f58ffcdc264308f60f79211` | Read from `llama.cpp.pin` (working-tree change) | Exact pin, single source |
| Dependency acquisition | pin only, no substitution | `git clone --depth 1` + `git fetch --depth 1 origin $PIN` + `git checkout FETCH_HEAD` | Now also asserts `HEAD == pin` |
| CMake arguments | repository contract | `-DLLAMA_CPP_DIR=…`, `-DGGML_STATIC=ON`, `-DGGML_SHARED=OFF`, `-DBUILD_SHARED_LIBS=OFF`, `-DLLAMA_BUILD_TESTS=OFF`, `-DLLAMA_BUILD_EXAMPLES=OFF`, `cppFlags "-O3 -DNDEBUG"` | Matches native CMake expectations |
| Gradle command | release, per ABI | `flutter build apk --release --split-per-abi` | Same command used in run 29 |
| APK output | two split APKs | `build/app/outputs/flutter-apk/app-{arm64-v8a,x86_64}-release.apk` | Confirmed by run 29 |
| NDK patch | `posix_madvise` → `madvise` | `sed` on `$LLAMA_CPP_DIR/src/llama-mmap.cpp`, applied only if the file exists | Target strings still present at the pin (002E.7 §C.4) |

### B.1 Dependency-chain findings

1. **Pin is now truly single-sourced.** At HEAD the workflow hard-codes the hash; the
   working tree reads `llama.cpp.pin` and rejects anything that is not 40 characters.
2. **No local revision assertion existed.** A complete-but-wrong checkout could configure and
   compile. Added: `git rev-parse HEAD` must equal the pin, otherwise the step fails.
3. **Required sources were only partly checked.** CMake fails on `tools/mtmd/mtmd.cpp` and
   `tools/mtmd/models/qwen3vl.cpp`; added an explicit post-checkout check for the four mtmd
   translation units plus `qwen3vl.cpp`, with a named missing file in the error.
4. **Acquisition never touches the network during CMake configure.** Confirmed: only the
   clone step fetches.
5. **The workflow does not install CMake explicitly.** This is a real configuration
   dependency on AGP auto-provisioning. It has not failed in practice (run 29), but it is
   not pinned by the workflow; left unchanged to keep the assignment narrow.

---

## C. Build evidence

**A new CI run was not performed.** The working tree is uncommitted, and this assignment
forbids committing, staging and pushing. No token or `gh` CLI is present, and even a
`workflow_dispatch` would execute `origin/main`'s workflow (no gate) against `origin/main`'s
code (without the 002E.5–002E.7 changes), which would validate nothing new.

For reference, the last real CI execution is:

| Item | Value |
|---|---|
| Workflow | Build Android APK (id `305253697`) |
| Run | #29, id `42036416036`, event `push` |
| Commit/ref | `979730cd8b8f4c58e2c20613932f5123807394c1` (`main`) |
| Job | `build`, success |
| Duration | 2026-11-05T13:30:54Z → 13:41:59Z |
| Artifacts | `besmartai-arm64-apk` 10,648,038 B; `besmartai-x86_64-apk` 10,792,330 B |
| Release | `v29`, `app-arm64-v8a-release.apk` 22.32 MB, `app-x86_64-release.apk` 24.15 MB |

That run built the **committed** code (pre-002E.5 native rewrite). It proves the toolchain
path works for that code; it does **not** validate this working tree.

| Stage | Result for this working tree | Evidence |
|---|---|---|
| Dependency acquisition | NOT PERFORMED | Static: pin/file/CMake paths resolve; clone sequence is `clone → fetch pin → checkout FETCH_HEAD`; HEAD assertion added |
| CMake configure | NOT PERFORMED | Static: NDK 28.2.13676358 and CMake 3.22.1 wired; `LLAMA_CPP_DIR` resolves to `<repo>/llama.cpp` |
| Native compilation | NOT PERFORMED | Static only (002E.7: 104/104 API identifiers present at the pin) |
| Native linking | NOT PERFORMED | — |
| `.so` generated | NOT PERFORMED for this tree | A `.so` from run 29 was extracted from the published APK and inspected (§D) |
| FFI symbols verified | PARTIAL | From the real run-29 `.so`: 8/10 present, 2 absent because that binary predates them; gate logic exercised locally |
| APK generated | NOT PERFORMED for this tree | Run-29 APKs exist and install `lib/<abi>/libllamafu.so` |

---

## D. Symbol verification

### D.1 Real artifact forensics (run 29)

The published release APKs were downloaded, and `libllamafu.so` was extracted from each:

| ABI | `.so` size | SHA-256 |
|---|---|---|
| arm64-v8a | 5,419,392 B | `635f3cd5df68db64083867d2b47fa50ed1a62b4cfba9012b898445893b179b9a` |
| x86_64 | 5,884,312 B | `bf9c8927d31bbdfacd91dbe49fd3c0f5e059bd010b7ab45aa0eee7a40bbb4af1` |

Both are ELF64 little-endian, `EM_AARCH64` / `EM_X86_64`, with 7,692 dynamic symbols and
**140** exported `llamafu_*` symbols, all `GLOBAL` `DEFAULT`. The `.so` files are stripped
but retain their dynamic export table.

| Symbol | Present in run-29 `.so` (arm64 / x86_64) | Defined in current working-tree source |
|---|---|---|
| `llamafu_init` | PRESENT / PRESENT | `llamafu.cpp:533` |
| `llamafu_complete` | PRESENT / PRESENT | `llamafu.cpp:626` |
| `llamafu_complete_stream` | PRESENT / PRESENT | `llamafu.cpp:5073` |
| `llamafu_complete_stream_ex` | **MISSING / MISSING** | `llamafu.cpp:5029` |
| `llamafu_read_stream_token` | PRESENT / PRESENT | `llamafu.cpp:5083` |
| `llamafu_free_string` | PRESENT / PRESENT | `llamafu.cpp:1725` |
| `llamafu_free` | PRESENT / PRESENT | `llamafu.cpp:1933` |
| `llamafu_free_checked_ex` | **MISSING / MISSING** | `llamafu.cpp:1743` |
| `llamafu_cancel_stream` | PRESENT / PRESENT | `llamafu.cpp:5136` |
| `llamafu_is_streaming` | PRESENT / PRESENT | `llamafu.cpp:5157` |

The two absences are **staleness, not a build defect**: those functions were introduced after
the run-29 commit. All ten are declared inside the header's `extern "C"` block
(`llamafu.h:9` … `1568`), so C linkage is correct by construction for the new build.

**Conclusion carried from this evidence:** the artifact currently published cannot satisfy
the current Dart bindings, and without a gate CI would have shipped it silently.

### D.2 Export visibility (open item from 002E.7)

Resolved for the committed code: a real Android build exports every `llamafu_*` symbol as
`GLOBAL` `DEFAULT`, so no visibility macro is required. This is confirmed from an actual
`.so`, not inferred from source.

### D.3 The new gate

Added as step **“Verify FFI exports in built libllamafu.so”**, placed after the APK build and
before artifact upload and release creation, so a bad binary cannot be published. It:

- locates `llvm-readelf` in the installed NDK and fails if absent;
- iterates every `build/app/outputs/flutter-apk/app-*-release.apk`;
- extracts `lib/*/libllamafu.so` from each APK with `unzip` and fails if an APK contains none;
- prints ABI, path, byte size and SHA-256 for each library;
- requires each of the ten names in `.dynsym` with `Ndx != UND`, `Bind == GLOBAL`,
  `Vis == DEFAULT` — i.e. an export `dlsym` can resolve, not merely a string in the source;
- fails the job on the first ABI with a missing export, and fails if no ABI was checked.

### D.4 Gate verification performed locally

The step's exact shell was extracted from the YAML and executed in Git Bash against the real
run-29 APKs, with a stand-in `llvm-readelf` that emits the true `.dynsym` in llvm-readelf's
`Num: Value Size Type Bind Vis Ndx Name` layout:

| Scenario | Result | Exit code |
|---|---|---|
| Real run-29 `.so` (8/10 exports) | Rejected; reported `MISS llamafu_complete_stream_ex`, `MISS llamafu_free_checked_ex` | 1 |
| Same table with the two symbols injected as defined `GLOBAL` `DEFAULT` | Passed for both `arm64-v8a` and `x86_64`; `FFI export gate passed for 2 ABI(s)` | 0 |

The workflow YAML parses with PyYAML, and both changed `run:` blocks pass `bash -n`
(GNU bash 5.3.9). This validates the gate's control flow and matcher, **not** CI execution.

---

## E. Tests

All commands run on the local machine, 2026-11-16. Android results are reported separately.

| Suite | Command | Result |
|---|---|---|
| `packages/llamafu` Dart | `flutter test --no-pub` | **116 passed**, exit 0 |
| Root Flutter | `flutter test --no-pub` | **3 passed**, exit 0 (one benign `df` warning from storage detection on Windows) |
| Host C++ helpers | MSVC 19.29, `/std:c++17 /W4`, 4 suites | **4/4 pass**: `BACKEND_LIFETIME_TEST_OK`, `GENERATION_GATE_TEST_OK`, `HANDLE_REGISTRY_TEST_OK`, `STREAM_BUFFER_TEST_OK` |
| Android instrumentation / device | — | **NOT RUN** — no build, no device |

Host tests compile only the helper headers; they are not evidence of Android compilation or
linkage.

---

## F. Changes

| File | Change | Why |
|---|---|---|
| `.github/workflows/build-apk.yml` | Pin assertion + required-source check in the clone step (~19 lines) | Phase 2: prove the checkout is exactly the pin and contains the mtmd sources the build needs |
| `.github/workflows/build-apk.yml` | New “Verify FFI exports in built libllamafu.so” step (~63 lines) | Phase 3: binary evidence from the generated `.so`, per ABI, with a hard failure |
| `Assignment_002E.8_CI_Android_Build_Report.md` | This report | Phase 8 |

The pre-existing single-sourcing of `llama.cpp.pin` in the workflow was preserved. Total
workflow diff vs HEAD: +85 / −1 (5 of those lines are the pre-existing change). No native
source, CMake, Gradle, Dart or pin file was modified.

---

## G. Remaining validation gap

1. **The current working tree has never been compiled for Android.** This is the central
   gap, and it is unchanged by this assignment. Everything in §D.1 concerns the previous
   committed binary.
2. **The new gate has never run in CI.** It is statically validated and locally exercised;
   its first real execution is the next push/PR.
3. **Android runtime/device behavior remains unverified** in every respect (load, generate,
   cancel, backpressure, dispose). Nothing here claims otherwise.
4. **002E.9 (emulator runtime) is deliberately not started or recommended yet.** Phase 6
   conditions it on a successful real APK build, which has not happened for this tree.
5. **Commit prerequisites:** the pushed change set must include `llama.cpp.pin`, the four new
   native headers, `lib/src/worker/*`, and the new tests. If they are omitted, CI fails at
   configure (`llama.cpp.pin` missing) or compile (headers missing).

---

## H. Verdict

**BLOCKED — CI execution unavailable**

Rationale:

- The build contract is now stronger and mechanically checked: exact pin, exact revision,
  required mtmd sources, and all ten FFI exports verified from the shipped `.so` per ABI.
- No new CI run could be produced: execution requires publishing the working tree (commit or
  push), which this assignment forbids, and no authorized trigger path exists in this
  environment.
- The only real Android binary available (run 29) is from an older commit. It confirms the
  toolchain and default export visibility, and it demonstrates the gate works — but it does
  not validate the current code.

No Android compile, link, artifact or runtime result is claimed for this working tree.

---

## I. Exact trigger/action required to close this assignment

**Status: unperformed.** This environment has no `gh` CLI, no `GITHUB_TOKEN`/`GH_TOKEN`, and
publishing the working tree is prohibited by this assignment's rules.

The workflow’s only triggers are `push` to `main`, `pull_request` to `main`, and
`workflow_dispatch`. A push to a non-`main` branch does **not** trigger it; a pull request
does.

Recommended (validates without publishing a release, because `Create Release` is gated on
`push` + `refs/heads/main`):

```bash
# 1. Include every build-critical file, including the currently untracked ones.
git add llama.cpp.pin .github/workflows/build-apk.yml \
        packages/llamafu/CMakeLists.txt packages/llamafu/android/build.gradle \
        packages/llamafu/android/src/main/cpp packages/llamafu/lib packages/llamafu/test \
        lib packages/llamafu/pubspec.yaml
git commit -m "Validate Android native build in CI with FFI export gate"
git push origin ci/002e8-native-validation

# 2. Open a PR targeting main (this is what triggers the workflow).
```

Alternative, after the branch exists remotely and with a token that has `actions:write`:

```http
POST /repos/Yanhozanam/BeSmart-AI/actions/workflows/305253697/dispatches
{"ref": "ci/002e8-native-validation"}
```

Expected job: **Build Android APK → `build`**. Evidence to record from that run: run id and
viewed commit, dependency revision (must print `llama.cpp HEAD verified:
b96b82fc852b83ea6f58ffcdc264308f60f79211`), whether “Verify FFI exports in built
libllamafu.so” passes for both ABIs, the printed `.so` SHA-256 values, and the two APK
hashes. Only then can `002E.8` be re-issued as PASS and `002E.9` (runtime) be considered.
