# FRONTEND_SPEC.md: build order for the PocketAI redesign

Read agents.md and design.md first. Branch: a new branch from reliability/002E (e.g. ui/graphite). One slice per assignment. Each slice ends with: tests green, golden PNGs listed with paths, report, STOP. The owner sends the PNGs to the designer for review before the next slice starts.

## Facts from the UI inventory (do not re-derive)
- 8 files hold UI: main.dart, onboarding (514 lines), download (645), chat (1114), settings (747), message_bubble, typing_indicator, app_colors, app_theme.
- l10n generated for en/fr (28 strings) but ZERO calls to AppLocalizations. About 180 hardcoded strings.
- Download lifecycle, switch flow and device gating live inside screens.
- No fonts, no assets, no goldens, 0 Semantics, text scale never tested.
- `Message.wasStopped` exists but is never rendered. Persist failures are never shown.

## Slice 0: foundations (no visual redesign yet)
**0A Theme and test harness.** Add AppTokens (ThemeExtension) with the design.md colours, spacing and radius constants, Inter font assets (owner supplies Inter 400/500/600 TTF in assets/fonts plus the OFL licence; if absent, use the default font and report), pubspec `fonts:` entry (this is allowed, no new package). Build ThemeData from tokens (no fromSeed). Keep AppColors alive until Slice 3 ends. Golden harness: `test/support/golden_harness.dart` that loads Inter via FontLoader, pumps a widget at text scale 1.0 and 1.3, and writes PNGs to `test/goldens/`. Add a contrast test for every text/background token pair (4.5:1).
**0B Logic out of screens** (test first, no visual change):
 1. `DownloadController` (ChangeNotifier) owns start/resume/cancel/verify, speed and ETA, error classification into UI reasons (interrupted, corrupted, unverified, loadFailed, storage), and exposes one immutable view state. DownloadScreen only renders it.
 2. `ModelSwitchFlow` in ModelProvider: resource check, confirmation requirement, select/upgrade, outcome. SettingsScreen only renders dialogs from its result.
 3. `DevicePolicy`: the RAM and free-storage gating (now hardcoded in onboarding) as one tested function with the thresholds in ModelConfig.
 4. ChatProvider: `Message.saveFailed` (in-memory) plus `retrySave(index)`; `continueResponse()` that sends the user turn "Continue". Tests for both.
 5. Startup: `ModelManager` load timeout signal exposed as a UI flag after 20 s (or a pure UI timer in a controller); Retry calls the existing reload.
 Gate: all old tests still pass; new tests for each controller with fakes.
**0C Localisation.** Move every user-visible string in the five screens and two widgets into app_en.arb and app_fr.arb (placeholders for sizes and names), replace with AppLocalizations calls, make language switching rebuild the MaterialApp live (replace the `_LanguageNotifier` stub). Test: pump a screen in `fr` and assert a French string. Test that no `Text('literal')` remains in lib/screens and lib/widgets (source scan, allowed list for debug-only strings). One commit per screen.

## Slice 1: chat
Files allowed: lib/screens/chat_screen.dart, lib/widgets/* (new components), lib/theme/*, lib/l10n/*, tests. Build AppHeader, MessageList, MessageBubble (no invented header, no bold regex, plain text), InterruptedTag, NotSavedTag, Composer (Stop swap, reason line while loading), ModelBanner (one at a time), empty state with Pip idle, TypingIndicator replaced by Pip thinking, streaming avatar Pip writing. Remove thumbs and the attachment overlay. Build Pip as a CustomPainter with states idle, thinking, writing, honouring reduce-motion.
Goldens (each at scale 1.0 and 1.3): empty chat, user + assistant, generating (thinking), generating (writing), stopped reply with tag, not-saved message, model banner for each ModelStatus that chat shows, loading-disabled composer.
Tests: tap-target guideline, labeledTapTargetGuideline, Semantics labels on every icon button, Continue sends "Continue", Retry calls retrySave.

## Slice 2: model screens
Files: download_screen.dart, main.dart `_StartupLoadingScreen` replacement, state widgets, tests. Implement StateCard and these states exactly as design.md section 7: No model, Downloading, Interrupted, Verifying, Unverified, Corrupted, Loading (with 20 s hint and Retry), Load failed. Pip wake and oops. Back-press during download keeps the Cancel/Keep dialog.
Goldens: one per state at 1.0 and 1.3. Tests: each state shows its primary action; corrupted never shows raw error text; no file paths or exception strings are visible.

## Slice 3: settings and onboarding
One TierCard, one ClearChatDialog, shared dialog style, working language selector, tier switch dialogs (failed, refused, in use, confirm), model management section by status, Debug Info only in debug builds and without absolute paths in release. Delete the old AppColors and every remaining Colors.* usage; add a test that fails if either appears in lib/.
Goldens: onboarding pages, settings (ready, no model), switch dialogs, delete dialog, language fr.

## Slice 4: polish
Pip happy (download finished), reduce-motion test, full text-scale 1.3 pass, a11y pass, goldens refreshed. Light theme is NOT in scope.

## Blocked until real signals exist (do not build)
Phone warm, out-of-memory screen, live memory pill, Fast/Balanced/Deep switch, markdown rendering (needs a package decision), attachments, feedback buttons.

## Per-slice assignment template
```
SLICE <n> <name>
Read agents.md, design.md, FRONTEND_SPEC.md.
Allowed paths: <list>. Forbidden: packages/, native, android/, .github/, pubspec* (except where stated).
Items: <from the slice, in order>. Logic items: test first RED/GREEN/mutation. UI items: widget test + golden at 1.0 and 1.3.
Gates: root tests, plugin tests, analyze (no new warnings), forbidden-path diff empty.
Report: per item evidence, golden file paths, unverified list. Then STOP.
```
