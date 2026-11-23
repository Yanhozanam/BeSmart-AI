# UI inventory — BeSmart AI

Read-only audit of the current UI. Scope: everything under `lib/screens`, `lib/widgets`,
`lib/theme`, UI-related `lib/utils`, `lib/main.dart`, and `lib/l10n` (generated strings that
the UI is supposed to consume). No code was changed.

- Branch: `reliability/002E`
- Method: static reading of source at `HEAD`, plus `grep`-style counts. No app was run, no
  device or emulator was used, no golden images were produced.
- Anything not directly visible in source is marked **inferred**.

## Counting method (applies to section 5 of each file)

- **Colours**: `Color(0x…)` literals plus `Colors.*` usages. `AppColors.*` references are
  *not* counted as hardcoded; they are reported separately as token references.
- **User-visible strings**: literal text or templates that reach `Text`, `label`, `hintText`,
  `tooltip`, dialog `title`/`content`, or a snackbar. Import paths, storage keys, regexes,
  format fragments and debug tags are excluded. Counts are by hand from the extracted
  literals and are approximate by ±1 where a literal is split across lines.
- **Sizes/paddings**: numeric literals on lines that also contain a layout keyword
  (`EdgeInsets`, `SizedBox`, `width`, `height`, `circular(`, `Radius`, `fontSize`, `size:`,
  `minHeight`, `maxHeight`, `strokeWidth`, `blurRadius`, `elevation`, `spacing`,
  `runSpacing`, `Offset(`). This is a heuristic: it includes radii, icon sizes and font
  sizes, not only padding.

---

## 1. `lib/main.dart` — 180 lines

1. **Purpose**: process entry point; initialises storage/cache/logger, installs the two
   providers, the `MaterialApp` (theme + locales) and the startup route switch.
2. **Widgets**: `BeSmartAIApp` (StatelessWidget, app root), `_AppEntry` (StatefulWidget,
   chooses the first screen), `_StartupLoadingScreen` (private, shown only for
   `notLoaded`). `_AppEntry` is built by `BeSmartAIApp`; `_StartupLoadingScreen` by
   `_AppEntry`.
3. **Reads/calls**:
   - `StorageService().init()`, `.getOnboardingDone()`, `.getModelTier()`, `.getLanguage()`
   - `CacheManager().cleanOnStartup()`, `DebugLogger().init()`
   - `DeviceInfo.detect()` → `recommendedModelTier`
   - `ModelManager().initialize(tier:)`, `.statusStream`, `.info`, `.info.status`
   - constructs `ChatProvider` and `ModelProvider(service: ModelService(manager:))`
4. **ModelStatus / ModelInfo**: branches on `ModelInfo.status` only:
   - `notLoaded` → `_StartupLoadingScreen` (spinner + "Getting BeSmart ready…")
   - `ready` → `ChatScreen`
   - everything else (`missing`, `unverified`, `downloading`, `loadFailed`, `corrupted`,
     `error`) → `DownloadScreen`
5. **Counts**: colours 0; visible strings 1 ("Getting BeSmart ready…"; `title: 'BeSmart'`
   is app-switcher metadata, not in-tree text); sizes/paddings 1 (`SizedBox(height: 16)`).
6. **Navigation**: no push/pop of its own. It *selects* the root: `OnboardingScreen` when
   onboarding is not done, otherwise loading/chat/download by status.

## 2. `lib/screens/onboarding_screen.dart` — 514 lines

1. **Purpose**: three-page first-run carousel (offline, privacy, tier choice) that persists
   the tier and routes to chat or download.
2. **Widgets**: `OnboardingScreen` (public), `_OnboardingScreenState` builds the pages;
   private helper builders `_buildWhyOfflinePage`, `_buildHowItWorksPage`,
   `_buildChooseModelPage`, `_tierCard`, `_reqBadge`, `_scrollablePage`. Data class
   `_TierConfig`. Built by `_AppEntry` in `main.dart`.
3. **Reads/calls**: `DeviceInfo.detect()` → `ramMB`, `freeStorageMB`;
   `StorageService().setOnboardingDone()`, `.setModelTier()`;
   `ModelManager().isReady`, `.info.tier`; `ModelConfig.displaySizeForTier`,
   `.liteModelName`, `.stdModelName`.
4. **ModelStatus / ModelInfo**: no status branching. It reads `ModelManager().info.tier`
   once, on Continue, to decide whether the already-ready model matches the chosen tier.
5. **Counts**: colours 0 (43 `AppColors` refs); visible strings 22; sizes/paddings 71.
6. **Navigation**: `Continue` → `pushReplacement` to `ChatScreen` (model ready **and**
   `info.tier == selected`) or `DownloadScreen` (otherwise). No pop; onboarding is the
   root until replaced.

## 3. `lib/screens/download_screen.dart` — 645 lines

1. **Purpose**: download/verify/resume screen; owns the download lifecycle, speed/ETA
   estimates, error classification, and the hand-off to chat when the model becomes ready.
2. **Widgets**: `DownloadScreen` (public), `_DownloadScreenState`, and the extracted public
   `DownloadErrorActions` (test seam for the Retry / Verify buttons). Built by `_AppEntry`
   (main), `OnboardingScreen`, `SettingsScreen`, and the chat model-options sheet.
3. **Reads/calls** (mostly the `ModelManager` singleton directly):
   - `.statusStream`, `.info` (`tier`, `progress`, `status`, `errorMessage`),
     `.pendingDownloadTier`, `.isReady`, `.activeTier`
   - `.downloadModel(onProgress:, tier:)`, `.verifyExistingModel(tier:, onProgress:)`,
     `.canVerifyModel(tier)`, `.cancelDownload()`, `.cancelVerification()`
   - `ModelConfig.expectedSizeBytesForTier`, `.partialModelPathForTier`,
     `.displaySizeForTier`, `.liteModelName`, `.stdModelName`
   - `File` stat of the `.part` file; `formatModelSize`
4. **ModelStatus / ModelInfo**: `_onStatusChange` maps:
   - `error`, `loadFailed`, `corrupted` → error panel; `_isLoadError` when `loadFailed` or
     (`error` and progress ≥ 1.0); status text "Model downloaded but could not be loaded…"
   - `unverified` → trust-error panel ("failed its integrity check"), `canVerify` probe,
     optional "Verify existing file"
   - `ready` → navigates to chat
   - `downloading` → progress UI, speed, ETA, Cancel
   - `missing` / `notLoaded` → falls through to the "Preparing your AI model…" text while
     `_startDownload()` runs
   - Uses `info.progress`, `info.errorMessage`, `info.tier`.
5. **Counts**: colours 0 (37 `AppColors` refs); visible strings 24; sizes/paddings 46.
6. **Navigation**: on `ready` (and after `downloadModel` returns with `isReady`) →
   `pushReplacement` to `ChatScreen`, guarded by `_navigated`. `PopScope` intercepts back
   while downloading: dialog "Cancel download?" → Keep / Cancel (Cancel calls
   `cancelDownload()` then `pop`s twice). No other push.

## 4. `lib/screens/chat_screen.dart` — 1114 lines

1. **Purpose**: main chat surface: model status banner, message list, empty-state landing
   with suggestion cards, input bar, stop-generating pill, and a decorative attachment sheet.
2. **Widgets**: `ChatScreen` (public), `_ChatScreenState`, `_StopGeneratingPill`,
   `_AttachSheet`, `_AttachSheetContent` (+ state), data classes `_AttachItem`,
   `_SuggestionItem`. Built by `_AppEntry` (main), `OnboardingScreen`, `DownloadScreen`.
3. **Reads/calls**:
   - `context.read<ChatProvider>()`: `addListener`, `removeListener`, `messages`, `state`,
     `sendMessage`, `clearChat`, `regenerateLastResponse`, `sendFeedback(index,
     isPositive:)`, `deleteMessage(index)`, `cancelGeneration`
   - `Consumer<ModelProvider>`: `currentModel.status`, `currentModel.progress`,
     `currentTier`
   - `ModelConfig.liteModelName`, `.stdModelName`; enum `ChatState`
4. **ModelStatus / ModelInfo**: banner order:
   - `error`, `loadFailed`, `corrupted`, `unverified` → red banner "Model error — tap to fix"
     + Fix button
   - `missing`, `notLoaded` → amber banner "Model not downloaded — need AI?" + Download
   - `downloading` → green banner "Downloading Lite/Standard model… N%" (uses `progress`)
   - `ready` → green strip "`<model name>` ready"
   - any other → `SizedBox.shrink()`
   Message rendering also branches on `Message.isStreaming` (cursor, hidden footer) and
   `ChatState.loading` (typing indicator, disabled input, stop pill).
5. **Counts**: colours 6 plain `Colors.*` (`Colors.black` shadows ×3, `Colors.white` send
   icon, `Colors.transparent` ×2) + 75 `AppColors` refs; visible strings 52;
   sizes/paddings 126.
6. **Navigation**: app-bar menu → `push` `SettingsScreen`; "More" sheet → New Chat
   (clears, no nav), Settings (push), Clear Chat (dialog); banner Fix/Download → modal
   sheet → `push` `DownloadScreen` or `SettingsScreen`; attachment sheet is an
   `OverlayEntry`, not a route (no push/pop); Clear Chat confirm dialog uses `Navigator.pop`.

## 5. `lib/screens/settings_screen.dart` — 747 lines

1. **Purpose**: language choice, tier selection/switch, model management (download/delete),
   clear-chat, and a debug-info panel.
2. **Widgets**: `SettingsScreen` (public), `_SettingsScreenState` with builders
   `_buildTierOptions`, `_buildTierTile`, `_buildModelManagement`, `_buildSection`,
   `_buildRadioTile`. Built by `ChatScreen` (menu and banner sheet).
3. **Reads/calls**:
   - `StorageService()`: `getLanguage`, `getModelTier`, `setLanguage`, `setModelTier`
   - `Consumer<ModelProvider>`: `currentModel`, `currentTier`, `download()`,
     `deleteModel()`, `upgradeTier()`, `selectTierForDownload()`;
     `context.read<ModelProvider>()` for the switch
   - `context.read<ChatProvider>().clearChat()`
   - `DeviceInfo.detect()` → `ramMB`, `freeStorageMB`
   - `ModelConfig.modelPathForTier`, `.expectedSizeBytesForTier`, `.displaySizeForTier`,
     `.liteModelName`, `.stdModelName`; `formatModelSize`
   - `ModelSwitchOutcome`, `ModelDeletionFailed`
4. **ModelStatus / ModelInfo**: in `_buildModelManagement`:
   - `error`, `loadFailed`, `corrupted` → "Download failed" + Retry
   - `unverified` → "Model needs a clean download" + Retry
   - `ready` → "`<tier>` model ready" + Delete Model
   - anything else (`missing`, `notLoaded`, `downloading`) → "`<tier>` model not
     downloaded" + Download Model
   Tier tiles read `currentTier` and `currentModel.status == ready` for the "Active" badge.
5. **Counts**: colours 0 (83 `AppColors` refs); visible strings 68; sizes/paddings 83.
6. **Navigation**: back arrow → `pop`; tier switch success or failure →
   `push` `DownloadScreen`; dialogs for resource warning, switch confirmation, model-in-use,
   delete confirmation, delete failure, clear chat. No `pushReplacement`.

## 6. `lib/widgets/message_bubble.dart` — 386 lines

1. **Purpose**: renders one user or AI message, including the cream AI card, mascot badge,
   timestamp, feedback, copy, regenerate, and the user-message long-press sheet.
2. **Widgets**: `MessageBubble` (public, used by `ChatScreen`). Builds internal sheets and
   dialogs inline.
3. **Reads/calls**: `Message.content`, `.isUser`, `.timestamp`, `.isStreaming`; callbacks
   `onRegenerate`, `onFeedback`, `onEdit`, `onDelete`; `Clipboard.setData`;
   `ScaffoldMessenger.showSnackBar`. No provider/service access.
4. **ModelStatus / ModelInfo**: none. Branches on `Message.isStreaming` (cursor glyph,
   hides footer) and `isUser`.
5. **Counts**: colours 1 (`Colors.white` avatar icon) + 28 `AppColors` refs; visible strings
   11 (incl. 2 tooltips); sizes/paddings 60.
6. **Navigation**: long-press user bubble → `showModalBottomSheet` (Edit/Delete); Delete →
   confirm `AlertDialog`; both `Navigator.pop` the sheet/dialog only. No route push.

## 7. `lib/widgets/typing_indicator.dart` — 104 lines

1. **Purpose**: three-dot animated "assistant is typing" row with mascot badge.
2. **Widgets**: `TypingIndicator` (public), `_TypingIndicatorState`; built by `ChatScreen`
   as an extra list item while loading.
3. **Reads/calls**: none (self-contained `Timer.periodic`).
4. **ModelStatus / ModelInfo**: none.
5. **Counts**: colours 0 (5 `AppColors` refs); visible strings 0; sizes/paddings 12.
6. **Navigation**: none.

## 8. `lib/theme/app_colors.dart` — 58 lines

1. **Purpose**: the single static palette for the app.
2. **Widgets**: none (plain class of `static const Color`).
3. **Reads/calls**: none.
4. **ModelStatus / ModelInfo**: none.
5. **Counts**: 31 `Color(0x…)` literals (the whole palette); visible strings 0; sizes 0.
   Two tokens are unused anywhere: `userBubble`, `typingIndicatorBubble`.
6. **Navigation**: none.

## 9. `lib/theme/app_theme.dart` — 101 lines

1. **Purpose**: builds the one `ThemeData` used by the app (dark, Material 3).
2. **Widgets**: none; returns `ThemeData`.
3. **Reads/calls**: `AppColors` (31 refs), `ColorScheme.fromSeed`.
4. **ModelStatus / ModelInfo**: none.
5. **Counts**: colours 2 plain `Colors.transparent`; visible strings 0; sizes 16.
6. **Navigation**: none.

## 10. `lib/utils/size_formatter.dart` — 20 lines

1. **Purpose**: the single byte-count → display-size formatter (decimal MB/GB).
2. **Widgets**: none.
3. **Reads/calls**: none.
4. **ModelStatus / ModelInfo**: none.
5. **Counts**: colours 0; visible strings 3 unit suffixes ("GB", "MB", "KB"); sizes 0.
6. **Navigation**: none.

## 11. `lib/utils/debug_logger.dart` — 96 lines (UI-adjacent, no widgets)

1. **Purpose**: debug-only console/file logger; exposes `logDebug` used by providers and
   services. Not referenced by any screen.
2. **Widgets**: none. **Providers/services**: none.
3. **ModelStatus / ModelInfo**: none.
4. **Counts**: colours 0; visible strings 0 (diagnostic tags only); sizes 0.
5. **Navigation**: none.

## 12. `lib/l10n/app_localizations.dart` — 297 lines (generated)

1. **Purpose**: generated `AppLocalizations` base + delegate for `en`/`fr`.
2. **Widgets**: none. **Providers/services**: none.
3. **ModelStatus / ModelInfo**: none.
4. **Counts**: colours 0; strings 28 getters (plus delegate error text); sizes 0.
5. **Navigation**: none.
6. **Usage**: registered in `MaterialApp` but **never called** by any widget (see §E).

`app_localizations_en.dart` (94 lines) and `app_localizations_fr.dart` (94 lines): 28
translated getters each, 0 colours, 0 sizes, no widgets.

---

## A. Navigation map

```
main()
 └─ BeSmartAIApp (MaterialApp, locale from StorageService)
     └─ _AppEntry
         ├─ onboardingDone == false ──────────────► OnboardingScreen
         │                                              └─ Continue ──► pushReplacement
         │                                                    ├─ ChatScreen   (model ready + tier match)
         │                                                    └─ DownloadScreen
         └─ onboardingDone == true
             ├─ status == notLoaded ─────────────► _StartupLoadingScreen   (no exit)
             ├─ status == ready ─────────────────► ChatScreen
             └─ anything else ───────────────────► DownloadScreen
                                                      └─ status == ready ──► pushReplacement ChatScreen

ChatScreen
 ├─ app bar ☰ ────────────────────────────────► push SettingsScreen ──► back pop
 ├─ ⋮ menu ──► New Chat (clear, no nav)
 │           ├─ Settings ─────────────────────► push SettingsScreen
 │           └─ Clear Chat ───────────────────► dialog (pop)
 ├─ banner "Fix"/"Download" ──────────────────► modal sheet
 │           ├─ Download/Reload Model ────────► push DownloadScreen
 │           └─ Open Settings ────────────────► push SettingsScreen
 ├─ input + / attach ─────────────────────────► OverlayEntry sheet (not a route)
 └─ user bubble long-press ───────────────────► bottom sheet / dialog (pop only)

SettingsScreen
 ├─ back ─────────────────────────────────────► pop
 ├─ tier tap ─────────────────────────────────► push DownloadScreen
 └─ dialogs: resource warning, switch confirm, model-in-use, delete confirm,
    delete failure, clear chat
```

No other routes exist. There is no deep-link handling, no named routes, and no router.

---

## B. State → screen

| State | Rendered where today | Notes |
|---|---|---|
| First run / onboarding not done | `OnboardingScreen` (page 1) | Chosen in `_AppEntry` before any model check. |
| Model missing (onboarded) | `DownloadScreen` | `_startDownload()` begins immediately. |
| Downloading | `DownloadScreen`; `ChatScreen` banner | Download screen only if it is the current route. |
| Download paused / no connection | **NOT RENDERED** | There is no paused state. A network failure surfaces as `error`/`loadFailed` and "Download interrupted. Tap Retry". **Inferred**: a real "paused, waiting for network" UX does not exist. |
| Verifying | `DownloadScreen` | Progress bar + "Cancel verification"; uses `_isVerifying`. |
| Corrupted | `DownloadScreen` (error panel) and `ChatScreen` banner + `SettingsScreen` "Download failed" | Download screen's `_isLoadError` may be false for `corrupted`, so it shows the generic interrupted copy. |
| Unverified | `DownloadScreen` (trust panel + "Verify existing file"); `ChatScreen` banner; `SettingsScreen` "Model needs a clean download" | The only state with an in-place verify action. |
| Loading model | `_StartupLoadingScreen` at startup; `DownloadScreen` "Preparing your AI model…" after onboarding | Startup loading screen has **no** Retry/timeout/escape. |
| Ready / empty chat | `ChatScreen` landing | Greeting + 4 suggestion cards. |
| Generating | `ChatScreen` | `TypingIndicator` before first token; streaming bubble with `▌`; "Stop generating" pill; input disabled with "BeSmart is thinking…". |
| Stopped / interrupted reply | **NOT RENDERED** | `Message.wasStopped` is persisted but no widget reads it; a stopped reply looks identical to a finished one. |
| Message not saved | **NOT RENDERED** | `_persist` failures are logged (`logDebug`) and propagate; no banner/snackbar exists. |
| Failed switch | `SettingsScreen` → immediately `push` `DownloadScreen` | No dedicated "switch failed" message; the download screen is the only signal. |
| Out of memory | `DownloadScreen` load-error copy ("Your device may not have enough memory") | **Inferred** proxy only: this text is shown for any `loadFailed`, not from an OOM signal. |
| Storage low | `OnboardingScreen` and `SettingsScreen` resource warnings (`freeStorageMB < 5000`) | No persistent low-storage banner; `ChatScreen` never shows it. |
| Phone warm | **NOT RENDERED** | No thermal API, string or asset exists in `lib/`. |

---

## C. Contract the UI may call

### `ChatProvider` (`lib/providers/chat_provider.dart`)

| Member | Meaning |
|---|---|
| `List<Message> get messages` | Stored conversation, oldest → newest. |
| `ChatState get state` | `idle` or `loading` (stream open / about to open). |
| `bool get isGenerating` | True while `loading` or a streaming message exists. |
| `ChatProvider({StorageService?, ModelManager?})` | Loads stored messages on construction. |
| `Future<void> sendMessage(String content)` | Appends the user turn and streams a reply; no-op when empty or already generating. |
| `Future<void> editMessage(int index, String newContent)` | Truncates from `index`, re-sends the edited turn. |
| `Future<void> deleteMessage(int index)` | Removes one message from memory and storage. |
| `Future<void> regenerateLastResponse()` | Drops everything after the last user turn and answers again. |
| `Future<void> clearChat()` | Cancels any generation, then deletes all messages. |
| `Future<void> cancelGeneration()` | Stops the stream and keeps the partial reply (flagged stopped). |
| `void sendFeedback(int index, {required bool isPositive})` | Currently logs only; no backend. |
| `void dispose()` | Removes listeners / closes resources. |

`enum ChatState { idle, loading }`.

### `ModelProvider` (`lib/providers/model_provider.dart`)

| Member | Meaning |
|---|---|
| `ModelInfo get currentModel` | Latest manager state as seen by the service. |
| `ModelTier get currentTier` | Tier of `currentModel`. |
| `bool get isReady` | `currentModel.status == ready`. |
| `ModelProvider({ModelService?})` | Subscribes to the service and loads state. |
| `Future<void> download()` | Downloads the current tier; rethrows failures. |
| `Future<bool> deleteModel()` | Deletes the current tier; false when refused/busy. |
| `Future<ModelSwitchOutcome> switchTier(ModelTier)` | Plain tier switch. |
| `Future<ModelSwitchOutcome> upgradeTier(ModelTier)` | Switch, then delete the old file once the new one is live. |
| `void selectTierForDownload(ModelTier)` | Points the next download at a tier without touching the live model. |
| `bool isModelReady(ModelTier)` | Ready **and** that tier. |
| `void dispose()` | Unsubscribes and disposes the service. |

### `ModelService` (`lib/services/model_service.dart`)

| Member | Meaning |
|---|---|
| `Stream<double> get progressStream` | Download progress fractions. |
| `ModelInfo get currentModel` | Mirrors the manager's `ModelInfo`. |
| `ModelTier get currentTier` | Tier of `currentModel`. |
| `ModelService({ModelManager?})` | Subscribes to the manager's status stream. |
| `Future<ModelSwitchOutcome> setTier(ModelTier)` | Refuses while generating; switches and reports the real outcome. |
| `Future<ModelSwitchOutcome> upgradeTier(ModelTier)` | `setTier`, then best-effort delete of the previous tier. |
| `void selectTierForDownload(ModelTier)` | Targets the next download; keeps a live model serving. |
| `Future<void> downloadCurrentTier()` | Sets `downloading`, streams progress, maps failure to `error`. |
| `Future<bool> deleteModel()` | False when active-tier or busy; otherwise `missing`. |
| `Future<void> loadState()` | Re-reads readiness into `currentModel`. |
| `Future<bool> checkModelExists()` | True when the manager is ready. |
| `Future<bool> tryInitializeModel()` | Reloads the current tier. |
| `bool isModelReady(ModelTier)` | Ready **and** that tier. |
| `void dispose()` | Cancels the subscription, closes progress. |

`enum ModelSwitchOutcome { switched, alreadyActive, refusedGenerating, failed }`.

The UI also bypasses these and calls `ModelManager()` directly (see
`download_screen.dart`, `onboarding_screen.dart`, `main.dart`):
`statusStream`, `info`, `pendingDownloadTier`, `isReady`, `activeTier`,
`initialize(tier:)`, `downloadModel(onProgress:, tier:)`, `verifyExistingModel(tier:,
onProgress:)`, `canVerifyModel(tier)`, `cancelDownload()`, `cancelVerification()`.

### `ModelStatus` (exact meanings from the enum docs)

| Value | Meaning |
|---|---|
| `missing` | No model file installed for the selected tier. |
| `notLoaded` | File exists but no backend is loaded yet: startup load running, or installed but never loaded. |
| `unverified` | File installed but failed the startup trust check (size ≠ catalog, or marker missing/stale). Deliberately not loaded. |
| `downloading` | A download is in progress. |
| `ready` | Backend loaded and able to answer. |
| `loadFailed` | Last load attempt failed; the file may still be present. |
| `corrupted` | Downloaded bytes did not match the catalog digest; file deleted, never loaded. |
| `error` | A download (or another operation) failed. |

`ModelInfo` fields: `status`, `displayName`, `progress` (0–1), `errorMessage` (nullable),
`tier`. Getters: `isReady`, `error` (= `errorMessage`), `sizeMB`, `label`. Plus `copyWith`.

---

## D. Theme

- **Palette**: `lib/theme/app_colors.dart`, 31 `static const Color(0x…)` tokens
  (green primary `#2ECC71`, near-black background `#121212`, cream AI card `#F5F1E8`,
  status banner colours). Referenced ~300 times via `AppColors.*`.
- **ThemeData**: `buildAppTheme()` returns a single **dark** Material 3 theme:
  `ColorScheme.fromSeed(seedColor: primary, brightness: dark)` plus overrides for
  `error`/`surface`; component themes for app bar, card, dialog, snackbar, filled/outlined
  buttons, icon button, text theme, input decoration.
- **Dark mode**: dark only. There is no `themeMode`, no `darkTheme`, no `lightTheme` and no
  light palette. `Brightness` is hard-coded to dark.
- **Typography**: the `TextTheme` sets colours only; no `fontFamily`, no font sizes beyond
  widget-level `TextStyle`s (10–24 px). Default platform font (Roboto on Android) is used.
  Two places use `fontFamily: 'monospace'` for error/debug text.
- **Text scale**: never read or constrained (`MediaQuery.textScaler` / `textScaleFactor`:
  0 references). Flutter's default scaling applies, but fixed-height containers may clip.
- **Fonts/assets (pubspec)**: no `fonts:` section, no `assets:` section, and no `assets/`
  directory exists. Only `uses-material-design: true` (Material icon font).
- **Localisation config**: `generate: true` plus a `flutter_intl` block
  (`arb_dir: lib/l10n`, `output_dir: lib/l10n`, class `AppLocalizations`). Generated files
  are checked in.

---

## E. Accessibility and i18n

- **Semantics**: 0 explicit `Semantics`, `semanticLabel`, `ExcludeSemantics` or
  `MergeSemantics` usages. Icons rely on Material defaults; decorative mascot icons have
  no exclusion.
- **Tooltips**: 2, both in `message_bubble.dart` (`Regenerate`, `Copy`).
- **i18n files**: `lib/l10n/app_en.arb`, `lib/l10n/app_fr.arb`, generated
  `AppLocalizations{En,Fr}` (28 strings each). `MaterialApp` registers the delegate and
  supported locales `en`/`fr`.
- **Actual i18n usage**: **zero**. No screen or widget calls `AppLocalizations.of(context)`.
  All UI chrome is hardcoded English. The Settings language radio only persists a string;
  it changes `ChatProvider`'s canned/error messages (which read
  `StorageService.getLanguage()`), but **not** any screen text. `_LanguageNotifier` in
  `main.dart` has an empty `_listenForChanges` stub, so switching language does not rebuild
  `MaterialApp` in the running session. **Inferred**: the language switch is effectively
  dead UI.
- **Touch targets below 48 dp** (source-level):
  - `message_bubble.dart`: feedback thumbs are a bare `GestureDetector` around an 18 px
    `Icon`; Regenerate and Copy are `IconButton`s with `padding: EdgeInsets.zero` and
    `constraints: BoxConstraints()` around 16–18 px icons.
  - `chat_screen.dart`: banner "Fix"/"Download" `TextButton`s use
    `minimumSize: Size.zero` and `tapTargetSize: shrinkWrap`; the send button is a 40×40
    container.
  - `onboarding_screen.dart` / `settings_screen.dart`: tier cards are `GestureDetector`s
    (large area, but no ink/semantic button role).
  - `download_screen.dart`: Retry/Verify are normal-sized buttons (OK).

---

## F. UI tests

Only three test files pump widgets. No golden setup exists: no `matchesGoldenFile`, no
`test/goldens` or `*.png` fixtures, no `flutter_test_config.dart`.

| File | Pumps | Covers |
|---|---|---|
| `test/widget_test.dart` | `BeSmartAIApp` | Onboarding shows "Works Offline" when no model. (Its other two tests are provider-only: canned reply + clearChat, and re-entrant send.) |
| `test/startup_first_frame_test.dart` | `BeSmartAIApp` with a gated manager | First frame builds while the load never finishes; loading text/spinner present; manager stays `notLoaded`. Also a source-level check that `main` never awaits the load, and a provider test for send-during-load. |
| `test/no_mock_ui_test.dart` | `DownloadErrorActions` (both branches) and `SettingsScreen` delete dialog | No visible `Text` contains "mock" (case-insensitive) in load-error, generic-error and delete-confirmation states; Retry remains. |

**Coverage gaps**: nothing pumps `ChatScreen`, `OnboardingScreen` beyond page 1, a real
`DownloadScreen` state, `MessageBubble`, `TypingIndicator`, the attachment sheet, or the
tier-switch dialogs.

---

## G. Risks

**Business logic inside widgets**
- `download_screen.dart` owns the download/verify lifecycle, resume detection, speed and
  ETA math, error classification, and its own navigation — the largest logic surface in UI.
- `settings_screen.dart` owns the whole switch flow: resource check, two confirmations,
  persistence, `selectTierForDownload` fallback, and navigation.
- `onboarding_screen.dart` owns device gating thresholds (`ramMB >= 4096 &&
  freeStorageMB >= 5000`) and writes storage directly.
- `chat_screen.dart` builds provider callbacks inline (edit truncates + deletes + refocuses).
- `message_bubble.dart` fabricates the AI card header via `_getAcknowledgment`, which
  returns "No problem!" for **every** reply that does not start with a pleasantry — the
  header is frequently wrong, and it also runs a regex-based bold parser over model output.

**Duplication**
- Tier card exists twice: `_tierCard` (onboarding) vs `_buildTierTile` (settings), with
  duplicated RAM/storage copy and "Recommended"/"Active" badges.
- "Clear Chat" confirmation dialog duplicated verbatim in `chat_screen.dart` and
  `settings_screen.dart`.
- Mascot badge container re-implemented in 5 places (`message_bubble`, `typing_indicator`,
  chat landing, download, onboarding).
- Alert-dialog chrome (`surface`, 16 px radius, TextButton colours) repeated ~10 times even
  though `dialogTheme` already sets it.
- `'Lite'`/`'Standard'` string mapping repeated ~10 times; tier icons repeated.

**Dead or non-functional UI**
- `lib/l10n/*` is entirely unused (see §E); the language selector has no visible effect.
- `AppColors.userBubble` and `AppColors.typingIndicatorBubble` are unused tokens.
- `_LanguageNotifier._listenForChanges` is an empty stub.
- Attachment sheet is decorative: Photo/Camera/File only show "`<type>` attachment coming
  soon"; Voice shows "Voice input coming soon". No picker is wired.
- `sendFeedback` only logs.
- `Message.wasStopped` is persisted but never rendered.

**Restyle hazards**
- 52+ hardcoded user strings in `chat_screen`, 68 in `settings_screen`, 24 in
  `download_screen` → any copy change or i18n pass touches every file.
- 7 raw `Colors.*` usages outside `AppColors` (6 in chat, 1 in bubble) plus 2 in the theme
  will not follow a palette change.
- Fixed sizes/heights everywhere (badges 28 px, avatar radius 14, 40×40 send button,
  60 px attachment placeholder) combined with 10–24 px fonts will clip under large text
  scale or long translations.
- Layout is `Column` + `Spacer` with fixed paddings on small screens; onboarding mitigates
  this with `SingleChildScrollView`, the download screen does not.

**Other**
- `_StartupLoadingScreen` has no timeout, Retry or "continue anyway": a hung load is a dead
  end.
- `SettingsScreen`'s "Active" badge uses `provider.currentTier`, while the selected tile
  uses local `_selectedTier`; the two can disagree after an external switch/download.
- `SettingsScreen` Debug Info builds a fresh `Future` on every build (its
  `FutureBuilder` never settles in tests) and prints the absolute model path.
- `DownloadScreen` displays `e.toString()` (prefix-stripped) for download failures, which
  can expose HTTP/path detail to the student.
- Android back on `DownloadScreen` cancels a multi-hundred-MB download after a dialog;
  there is no "continue in background" option.

---

## Unverified / inferred

- No runtime inspection: all state→screen claims are from static control flow.
- "Download paused/no connection", "out of memory", "phone warm" have no explicit source
  states; their rows in §B are **inferred** from the absence of such states plus the nearest
  existing copy.
- Touch-target sizes are derived from widget code, not measured on a device.
- No release build or screenshot was produced, so visual clipping/contrast claims are
  **inferred**.
