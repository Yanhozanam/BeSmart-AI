# Assignment 002E.7 — Android Native Build & Runtime Validation

**Objective:** determine whether the real Android native stack (NDK + CMake + pinned
`llama.cpp`) compiles, links, loads, and runs — and report the truth, not an inference.

**Date:** 2026-11-13
**Method:** environment probing with exact executables, dependency-contract verification
against the pinned upstream revision, and static API-drift analysis of `llamafu.cpp`
against the real pinned headers. No Android build was attempted, because this machine
cannot perform one. No code was changed.

---

## A. Baseline

Recorded before any inspection or modification.

| Item | Value |
|---|---|
| Branch | `main` |
| HEAD | `a959791bde5bec305ce5764d59ed3740abe9d46d` |
| Upstream relation | `main...origin/main [behind 1]` (`git rev-list --left-right --count origin/main...HEAD` → `1 0`) |
| Staged changes | none |
| `git stash list` | empty |
| Commits / pushes / resets / cleans / stashes | none performed |
| Working tree | 10 tracked files modified, plus pre-existing untracked files |

Tracked modifications (pre-existing user work, preserved untouched):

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

Other pre-existing untracked items: `.agents/`, `skills-lock.json`, four `*.obj` files at
the repository root, `llama.cpp.pin`, the four new native headers
(`backend_lifetime.h`, `generation_gate.h`, `handle_registry.h`, `stream_buffer.h`), and
the new tests under `packages/llamafu/test/`.

The three app-side files were read but not modified:

- `lib/services/llm_service.dart` — pre-existing diff: reset `_llamafu` before reload in
  `initialize()`, and null-then-close in `dispose()`.
- `lib/providers/chat_provider.dart` — pre-existing diff: cancel on stream timeout, clear
  `_activeCompleter`, invalidate generation on `dispose()`.
- `lib/screens/settings_screen.dart` — pre-existing diff: remove an unused l10n import.

**State at end of assignment:** identical. `git status --porcelain` output before and after
is the same set of entries; the only new file is this report.

---

## B. Environment

All checks used executables or direct path probes. Environment variables were never treated
as proof of availability.

| Component | Required | Detected | Status |
|---|---|---|---|
| Flutter | 3.44.4 (CI pin) | 3.44.4 stable, `C:\dev\flutter` | OK |
| Dart | 3.12.2 (bundled) | 3.12.2 | OK |
| JDK | 17 (CI pin); project source/target 17 | OpenJDK **21.0.10** at `C:\Program Files\Android\Android Studio2\jbr`; `java`/`javac` not on PATH | Present, not CI-pinned 17; AGP 8.11.1 + Gradle 8.14 accept 21 — **not the blocker** |
| Android SDK | SDK with platforms 35/36 | `ANDROID_HOME=C:\Users\HP15s\AppData\Local\Android\Sdk`; **directory does not exist**; `flutter doctor`: “Android SDK not found at this location” | **MISSING — blocks build** |
| Compile SDK | `compileSdk 36` (app), `35` (llamafu plugin) | none installed | **MISSING — blocks build** |
| Android build-tools | AGP 8.11.1 default (35.0.0 or newer) | none | **MISSING — blocks build** |
| Android NDK | **28.2.13676358** (`android/app/build.gradle`) | none; `ndk-build` not found; no `ndk` directory under LocalAppData/Program Files | **MISSING — blocks native build** |
| CMake | **3.22.1** (`packages/llamafu/android/build.gradle`) | no `cmake` on PATH; no SDK CMake package | **MISSING — blocks native build** |
| Ninja | Bundled with SDK CMake | no `ninja` on PATH | **MISSING — blocks native build** |
| Gradle | Wrapper `gradle-8.14-all` | wrapper JAR/properties present; distribution **not** in `~/.gradle/wrapper/dists`; no system `gradle` | **MISSING (would require download)** |
| adb | platform-tools | not found; `platform-tools\adb.exe` absent | **MISSING** |
| Android device / emulator | At least one API 26+ target | `flutter devices` → Windows + Edge only; `flutter emulators` → “Unable to find any emulator sources” | **NONE** |
| RAM | Practical NDK + llama.cpp build: ≥8 GB | **3.68 GB visible**, 0.31 GB free at probe time; 10 GB pagefile | **BELOW PRACTICAL MINIMUM** |
| Disk | ~15 GB free for SDK/NDK/build | `C:` 114.76 GB free, `D:` 225.84 GB free | OK |
| CPU | — | Intel i3-1215U, 6 cores / 8 threads | OK (secondary to RAM) |
| Host C++ compiler | (host tests only) | VS 2019 Build Tools 16.11 / MSVC present | Not usable for Android |
| `llama.cpp` | Pinned revision at `<repo>/llama.cpp` | **absent**; no checkout found under `C:\dev`, `C:\src`, `C:\projects`, `D:\`, or the user profile | **MISSING — blocks build** |

### B.1 Build-safety assessment on 4 GB

**A full native Android build is not realistically safe on this machine.**

- The project itself sets `org.gradle.jvmargs=-Xmx4g` in `android/gradle.properties`, which
  exceeds the 3.68 GB of physical RAM before the NDK compiler, CMake, Ninja, and the Dart
  toolchain allocate anything.
- `android/` already contains four JVM out-of-memory crash dumps from this same
  OpenJDK 21.0.10 runtime (`hs_err_pid16216/3860/5588/7388.log`, June 2026). They are
  `Native memory allocation ... failed` failures; the logs do not record which process
  crashed, so they are evidence of memory pressure, not proof of a specific Gradle run.
- Compiling llama.cpp + ggml + mtmd for even one ABI is a multi-GB, multi-minute build;
  with 0.3 GB free physical memory it would thrash the pagefile and likely fail late after
  a long, expensive attempt.

Combined with the absence of SDK/NDK/CMake/Ninja and the explicit prohibition on
auto-installing toolchains, attempting the build was ruled out. No partial or substitute
build was performed.

---

## C. Dependency contract (`llama.cpp.pin`)

### C.1 Pin

```text
llama.cpp.pin -> b96b82fc852b83ea6f58ffcdc264308f60f79211
```

40 lowercase hex characters. Both CMake builds read this file, `STRIP` it, and
`FATAL_ERROR` unless it matches `^[0-9a-f]+$` and is exactly 40 characters.

### C.2 Local revision

**Not available.** `llama.cpp/` does not exist anywhere searched, so there is no local
revision to verify. Per the assignment, nothing was cloned and the pin was not changed.

### C.3 How the repository expects the dependency to be obtained

- CI (`.github/workflows/build-apk.yml`) clones `ggml-org/llama.cpp`, fetches the pin, and
  checks out `FETCH_HEAD`, exporting `LLAMA_CPP_DIR`.
- The Android CMake error message documents the same clone/fetch/checkout sequence.
- There is no `.gitmodules`; the build performs no network access during configure.

### C.4 Contract verification performed (read-only)

| Check | Result |
|---|---|
| Pin file exists at repo root | Yes |
| Android CMake pin path resolves to repo root (`../../../../../../llama.cpp.pin`) | Yes — `C:\Users\HP15s\OneDrive\Desktop\PocketAI\llama.cpp.pin` |
| Desktop CMake pin path resolves (`../../llama.cpp.pin`) | Yes — same file |
| Gradle default `LLAMA_CPP_DIR` resolves (`${projectDir}/../../../llama.cpp`) | Yes — `<repo>\llama.cpp` (does not exist) |
| Pinned revision exists upstream | Yes — files fetched successfully at `ref=b96b82f...` from `raw.githubusercontent.com` |
| `tools/mtmd/mtmd.cpp` at pin | Present |
| `tools/mtmd/mtmd-audio.cpp` at pin | Present |
| `tools/mtmd/mtmd-helper.cpp` at pin | Present |
| `tools/mtmd/clip.cpp` at pin | Present |
| `tools/mtmd/clip-impl.h`, `clip.h` at pin | Present |
| `tools/mtmd/models/*.cpp` required by CMake (13 files) | All present, exact match |
| `vendor/miniaudio/miniaudio.h`, `vendor/stb/stb_image.h` | Present |
| `src/llama-mmap.cpp` still contains `posix_madvise` / `POSIX_MADV_*` (CI patch target) | Yes — the CI `sed` patch is still applicable |

**Observation (not a defect proven by a build):** neither CMake file verifies that the
local checkout's `HEAD` equals the pin. They validate the pin format and the presence of
required sources only, so a wrong-but-complete checkout would configure successfully. This
was not changed; it is a contract-hardening gap, not an observed failure.

### C.5 Static API-drift check against the pinned headers

Real headers were fetched at the pin (`include/llama.h`, `ggml/include/ggml.h`,
`tools/mtmd/mtmd.h`) and compared with every identifier used by `llamafu.cpp`:

| Check | Result |
|---|---|
| `llama_*` / `mtmd_*` / `ggml_*` function-style identifiers used in `llamafu.cpp` | **104 unique** |
| Present in pinned headers | **104 / 104** |
| Missing | **0** |
| `LLAMA_*` / `MTMD_*` / `GGML_*` constants used | 5; the only “miss” is `LLAMA_CPP_DIR`, a CMake variable, not an API constant |
| `clip_init` ABI | Code uses the pinned `struct clip_init_result` return value and `.ctx_v` / `.ctx_a` — matches the pin |
| `clip_context_params` fields used (`use_gpu`, `flash_attn_type`, `image_min_tokens`, `image_max_tokens`, `warmup`) | All exist at the pin |
| `clip_*` functions used | 14/14 declared in pinned `clip.h` (`clip_ctx_audio`/`clip_ctx_vision` are `Llamafu_s` fields, not functions) |

This is strong source-level evidence that `llamafu.cpp` targets the pinned llama.cpp API,
but it is **not a compile**. Name presence does not prove argument/type compatibility.

---

## D. Build

### D.1 Result

**Not performed. No compile, no link, no APK, no `.so`.**

This is an environment boundary, not a build failure: the SDK, NDK, CMake, Ninja, Gradle
distribution, and the pinned `llama.cpp` are all absent, and installing them is prohibited
without authorization. RAM also makes the attempt unsafe.

No host C++ build was substituted, and no host test is presented as Android evidence.

### D.2 Commands that were deliberately not run

```text
flutter build apk --release --split-per-abi     # would fail at SDK discovery / download Gradle
.\android\gradlew.bat app:assembleRelease       # Gradle 8.14 distribution not cached
cmake ... -DCMAKE_TOOLCHAIN_FILE=.../android.toolchain.cmake ...  # cmake absent
```

`flutter build apk` would additionally download the ~230 MB Gradle 8.14 distribution and
AGP dependencies before failing on the missing SDK. That is an installation action and was
not taken.

### D.3 Exact commands for a provisioned machine

Provisioning (requires explicit authorization; versions are the repository's own pins):

```powershell
$env:ANDROID_HOME = "C:\Users\HP15s\AppData\Local\Android\Sdk"
sdkmanager --sdk_root=$env:ANDROID_HOME `
  "platform-tools" "platforms;android-36" "platforms;android-35" `
  "build-tools;35.0.0" "ndk;28.2.13676358" "cmake;3.22.1"
flutter doctor --android-licenses
```

Dependency (exact pin, no substitution):

```powershell
git clone --depth 1 https://github.com/ggml-org/llama.cpp llama.cpp
cd llama.cpp
git fetch --depth 1 origin b96b82fc852b83ea6f58ffcdc264308f60f79211
git checkout FETCH_HEAD
git rev-parse HEAD   # must print b96b82fc852b83ea6f58ffcdc264308f60f79211
cd ..
```

Direct native build (recommended: isolates the C++ surface, lower memory than a full APK):

```powershell
cmake -S packages/llamafu/android/src/main/cpp -B build/android-arm64 -G Ninja `
  -DCMAKE_TOOLCHAIN_FILE="$env:ANDROID_HOME/ndk/28.2.13676358/build/cmake/android.toolchain.cmake" `
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-26 -DCMAKE_BUILD_TYPE=Release `
  -DLLAMA_CPP_DIR="$PWD/llama.cpp"
cmake --build build/android-arm64 --target llamafu -j 4
```

Then the application build:

```powershell
flutter pub get
flutter build apk --release --split-per-abi
```

Record for each command: exit code, full first error/warning if any, and the CMake cache
values (`CMAKE_ANDROID_NDK`, `CMAKE_CXX_COMPILER`, `CMAKE_CXX_COMPILER_VERSION`,
`CMAKE_MAKE_PROGRAM`).

### D.4 Expected artifacts

| Artifact | Expected path |
|---|---|
| Native library (direct build) | `build/android-arm64/libllamafu.so` |
| Native library (plugin intermediate) | `build/llamafu/intermediates/cmake/release/obj/arm64-v8a/libllamafu.so` |
| Merged/stripped library | `build/app/intermediates/{merged_native_libs,stripped_native_libs}/release/**/lib/arm64-v8a/libllamafu.so` |
| APK | `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` |
| APK (emulator) | `build/app/outputs/flutter-apk/app-x86_64-release.apk` |

---

## E. FFI binary verification

**No binary exists, so no binary verification was performed.** The following is
source-level only.

Required lookup set in `packages/llamafu/lib/src/llamafu_bindings.dart` (lines 366–406),
with native definitions in `llamafu.cpp`:

| Symbol | Defined in source | Confirmed in a built `.so` |
|---|---|---|
| `llamafu_init` | line 533 | **NOT VERIFIED — no binary** |
| `llamafu_complete` | line 626 | **NOT VERIFIED** |
| `llamafu_complete_stream` | line 5073 | **NOT VERIFIED** |
| `llamafu_complete_stream_ex` | line 5029 | **NOT VERIFIED** |
| `llamafu_read_stream_token` | line 5083 | **NOT VERIFIED** |
| `llamafu_free_string` | line 1725 | **NOT VERIFIED** |
| `llamafu_free` | line 1933 | **NOT VERIFIED** |
| `llamafu_free_checked_ex` | line 1743 | **NOT VERIFIED** |
| `llamafu_cancel_stream` | line 5136 | **NOT VERIFIED** |
| `llamafu_is_streaming` | line 5157 | **NOT VERIFIED** |

All ten are also declared in `llamafu.h` (`llamafu_init` at line 510).

### E.1 Export-visibility observation

`llamafu.h` wraps declarations in a plain `extern "C"` block. There is **no**
`__attribute__((visibility("default")))`, `JNIEXPORT`, or project `LLAMAFU_API` macro
anywhere in the header. Export therefore relies on the Android toolchain's default symbol
visibility. This is usually fine, but it means the export surface is unproven until
inspected. The first binary check must be:

```powershell
& "$env:ANDROID_HOME\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\llvm-readelf.exe" `
  --dyn-syms --wide build/android-arm64/libllamafu.so |
  Select-String 'llamafu_(init|complete|complete_stream|complete_stream_ex|read_stream_token|free_string|free|free_checked_ex|cancel_stream|is_streaming)$'
```

Also print the visibility column of `llvm-readelf --dyn-syms` and confirm the library's
`SONAME`/`NEEDED` entries (`liblog.so`, `libandroid.so`, `libc++_shared.so` if shared STL).
If symbols are hidden, the minimal fix would be adding a visibility macro — but that change
is **not** justified until the built binary proves it.

---

## F. Runtime

**No runtime test was executed.** There is no Android device, no emulator, no APK, and no
`libllamafu.so`. Nothing below is a result.

| Test | Result | Evidence |
|---|---|---|
| Application starts | NOT RUN | no device/emulator (`flutter devices`) |
| Model initialization succeeds | NOT RUN | no APK, no model on device |
| Invalid/missing model failure handled | NOT RUN | — |
| Model cleanup works | NOT RUN | — |
| Normal generation produces output | NOT RUN | — |
| Completion terminates | NOT RUN | — |
| Repeated generation | NOT RUN | — |
| Stream starts / tokens delivered / completion observed | NOT RUN | — |
| Token integrity (UTF-8) on device | NOT RUN | — |
| Cancellation terminates worker | NOT RUN | — |
| Generation after cancel | NOT RUN | — |
| Close/dispose | NOT RUN | — |
| Reopen without stale native state | NOT RUN | — |
| Repeated open/close cycles | NOT RUN | — |
| Stream + completion overlap | NOT RUN | expected native status below |
| Completion + completion overlap | NOT RUN | — |
| Stream + stream overlap | NOT RUN | — |
| Backpressure with slow consumer | NOT RUN | — |
| Recoverable failure → usable state | NOT RUN | — |

### F.1 Expected rejection statuses (from source, to be confirmed on device)

`generation_conflict_error()` in `llamafu.cpp` (lines 279–284) maps the **current owner**:

| Scenario | Current owner | Expected return |
|---|---|---|
| stream requested while completion active | completion | `LLAMAFU_ERROR_COMPLETION_BUSY` = **-44** |
| completion requested while stream active | stream | `LLAMAFU_ERROR_STREAM_BUSY` = **-43** |
| stream requested while stream active | stream | `LLAMAFU_ERROR_STREAM_BUSY` = **-43** |
| completion requested while completion active | completion | `LLAMAFU_ERROR_COMPLETION_BUSY` = **-44** |

Other relevant codes: `STREAM_NOT_DRAINED` -41, `STREAM_QUEUE_FULL` -42,
`STREAM_STALLED` -45. Production stream bounds: credit window 64 pieces, 4096 pieces /
1 MiB hard backstop, 30 s credit-wait timeout (`llamafu.h` lines 895–902).

### F.2 Runtime test harness for the provisioned machine

```powershell
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
adb shell am start -n com.besmartai.app/.MainActivity
adb logcat -c
adb logcat | Select-String 'flutter|llamafu|libc|DEBUG'
```

For deterministic concurrency tests, prefer an integration test (`flutter test
integration_test/...` on the device) that drives `Llamafu.complete`,
`Llamafu.completeStream`, `cancelStream`, and `close` directly, records each returned
`LlamafuError`, and asserts the codes in F.1. Backpressure requires a deliberately slow
consumer (pause the stream subscription) and a long generation; assert the native worker
blocks at the 64-credit window rather than growing memory, and that a stalled consumer
surfaces `-45` after 30 s.

---

## G. Changes made

**None.** No source, build, workflow, or configuration file was modified.

The only file created is this report. Pre-existing user modifications were read and left
intact. No commit, stage, reset, clean, stash, or discard was performed.

---

## H. Remaining blockers

Brutally precise:

1. **No Android SDK.** `ANDROID_HOME` and `android/local.properties` both point to
   `C:\Users\HP15s\AppData\Local\Android\Sdk`, which does not exist. `flutter doctor`
   reports “Android SDK not found at this location”. Every Android path is blocked here.
2. **No NDK 28.2.13676358.** Required by `android/app/build.gradle`; absent.
3. **No CMake 3.22.1.** Required by `packages/llamafu/android/build.gradle`; absent.
4. **No Ninja.** Bundled with the missing SDK CMake; absent.
5. **No Gradle distribution.** Wrapper declares 8.14; the distribution is not cached and
   any Gradle invocation would download it.
6. **No `llama.cpp`.** The pinned revision is not on disk. Cloning was not performed.
7. **No adb / platform-tools, no device, no emulator.** Runtime validation is impossible.
8. **Insufficient RAM.** 3.68 GB physical (0.31 GB free at probe), with the project
   configured for a 4 GB Gradle heap. Prior JVM OOM dumps exist in `android/`. Even with
   the SDK/NDK installed, a full native build here would be unreliable and likely fail
   after long thrashing.
9. **Network instability observed.** One GitHub API call failed DNS resolution; `curl`
   initially failed TLS revocation checks (`CRYPT_E_REVOCATION_OFFLINE`). Automated
   downloads cannot be assumed to succeed.

### H.1 Verification ladder (do not collapse)

| Level | Status | Basis |
|---|---|---|
| Source-level verified | **YES (this assignment)** | 104/104 API identifiers present at pin; mtmd/clip/vendor tree matches; pin wiring resolves |
| Host-native verified | **Not re-run here** (002E.6: helper headers + MSVC, 116 Dart tests, 4 host suites) | `llamafu.cpp` itself has never been compiled against real llama.cpp headers |
| Android compile verified | **NO** | no toolchain, no dependency |
| Android link verified | **NO** | no `.so` |
| Android runtime verified | **NO** | no APK, no device |
| Device verified | **NO** | no device/emulator |

### H.2 Can CI perform this validation instead?

**Compile/link/APK: yes, and it already targets it.** `.github/workflows/build-apk.yml`
installs Java 17, Flutter 3.44.4, NDK 28.2.13676358, clones the pin, patches
`llama-mmap.cpp`, and runs `flutter build apk --release --split-per-abi`. It has not been
executed in this environment, so its success is unverified here. Two gaps:

- It does **not** inspect the produced `.so`, so the ten FFI exports and their visibility
  are unchecked. Adding an `llvm-readelf --dyn-syms` assertion (fail if any of the ten is
  missing) closes this cheaply.
- It does **not** run the application. Runtime requires an emulator job (Linux runners with
  KVM and `reactivecircus/android-emulator-runner`) or a self-hosted device runner. Emulator
  coverage would be x86_64 only; arm64 device behavior (threading, memory, model speed)
  would still need hardware.

---

## I. Verdict

**BLOCKED — environment prevents Android validation**

Rationale:

- The pinned dependency contract is coherent and was verified against the real upstream
  revision: the pin is single-sourced, both CMake builds resolve it correctly, all required
  mtmd/clip/vendor sources exist, and all 104 llama.cpp API identifiers used by
  `llamafu.cpp` exist in that revision's headers.
- No Android compile, link, packaging, symbol check, or device run was possible: the SDK,
  NDK, CMake, Ninja, Gradle distribution, `llama.cpp`, adb, and any device/emulator are
  absent, and the 3.68 GB RAM makes an attempt unsafe.
- No source change was made, because no build or runtime failure was observed. The two
  observations worth carrying forward — no local revision assertion in CMake, and no
  explicit export-visibility decoration — are unproven and must be tested against a real
  built library before any fix is justified.

Android build and runtime validation remain **unverified**. No production-readiness claim
is made.
