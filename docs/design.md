# PocketAI design.md (v0.2)

Source of truth for how the UI looks and behaves. If a screen needs something this file does not cover, STOP and ask. Architecture rules live in agents.md; the build order lives in FRONTEND_SPEC.md.

## 1. Principles
1. Offline-first and honest. Show real state only (model, loading, errors). Never fake cloud behaviour, never show a feature that does not work.
2. Calm. Dark graphite, white-gray text, almost no colour. Colour is only for status.
3. Cheap on a 4 GB phone. No blur, no heavy shadows, few animations, `const` widgets, smooth list while tokens stream.
4. Errors are recoverable. Every error says what happened, whether the chat is safe, and offers one primary action.
5. Not student-only. Copy works for any adult user.

## 2. Colour tokens (dark is the only theme for now)
| Token | Hex | Use |
|---|---|---|
| bg | #0B0B0C | screen background |
| surface | #141416 | cards, input, sheets, dialogs |
| surfaceAlt | #1D1D20 | user bubble, chips, segmented controls |
| border | #2A2A2E | dividers only (decorative) |
| borderStrong | #6A6A72 | input outlines, outline buttons, selected cards |
| text | #F2F2F3 | primary text |
| textMuted | #9A9AA1 | secondary text |
| accent | #ECECEE | primary button fill, selected outline |
| accentSoft | #26262A | selected background |
| onAccent | #0B0B0C | text/icons on accent |
| ok / okSoft | #7BD8A4 / #12261C | ready |
| warn / warnSoft | #F2B26B / #2E2112 | interrupted, unverified, interrupted download |
| danger / dangerSoft | #FF7B7B / #301717 | failed, corrupted, not saved |

Rules: tokens live in one `ThemeExtension` (AppTokens). No hex and no `Colors.*` in widgets. Status never relies on colour alone: always icon or word too. Contrast of text on its background must be at least 4.5:1 (checked in a test). `borderStrong` must be at least 3:1 on `bg`, `surface` and `surfaceAlt`; use it for anything the user has to find and tap. `border` is for dividers only and does not need to meet 3:1. The old `AppColors` is deleted when the last screen has migrated. Light theme: later, same token names.

## 3. Typography
Inter, bundled as an asset (400, 500, 600), OFL licence file included. No runtime font fetching.
Sizes: caption 12, bodySmall 13, body 15, bodyLarge 16, title 20, headline 26. Line height 1.4 (1.5 for message text).
Must survive system text scale 1.3 with no clipping and no overflow. No fixed-height text containers.

## 4. Spacing, shape, motion
- Spacing scale: 4, 8, 12, 16, 20, 24. Screen side padding 16 (24 on onboarding). Named constants, no loose numbers.
- Radius: chips 10, cards 16, bubbles 18, input 26, sheets 26 (top), buttons 14.
- Elevation: none, use borders.
- Motion: 150 to 200 ms fades and slides only. Reduce-motion (MediaQuery.disableAnimations) turns all Pip animation off.
- Touch targets at least 48 dp, enforced by tests (androidTapTargetGuideline).

## 5. Components (each gets its own widget file and golden test in every state)
- **AppHeader:** menu button, title, status line (dot + word, e.g. "Lite . offline"). No memory pill until real data exists.
- **MessageList / MessageBubble:** user bubble right (surfaceAlt). Assistant text left, plain, NO invented header ("No problem!" is removed). Pip avatar 32 dp only while streaming and on error. Per-message actions: Copy, Regenerate (last reply only), long-press user message for Edit/Delete.
- **InterruptedTag:** under a reply with `wasStopped`: label "Stopped" + buttons Continue and Regenerate. Continue sends the normal user turn "Continue".
- **NotSavedTag:** under a message that failed to persist: danger text "Not saved" + Retry.
- **Composer:** text field, send (accent circle 48 dp). Becomes Stop while generating. Disabled with a reason line while the model is loading.
- **ModelBanner:** softTint background, 20 dp icon, one title, one line, one action. Max one banner on screen.
- **StateCard (full-screen/centred):** Pip + title + one line + one primary button + optional ghost button.
- **Sheet / Dialog:** one shared dialog style from `dialogTheme`, no hand-rolled AlertDialogs. Scrim 62%.
- **TierCard:** ONE widget for onboarding and settings. Shows name, real size from the catalog formatter, RAM note, badge (Recommended / Active).
- **Buttons:** primary (accent), outline, ghost. One primary per screen.
- **Progress:** 8 dp track, accent fill, warn fill when interrupted.

## 6. Pip (mascot, replaces the logo)
White-gray toy robot: rounded body, dark face plate, dot eyes, belly pocket, antenna bulb showing status. Fixed colours, not themed. Drawn with CustomPainter (no new package). Never decorative.
| State | When | Built in |
|---|---|---|
| idle | empty chat, onboarding | slice 1 |
| thinking | prompt sent, before first token | slice 1 |
| writing | tokens streaming | slice 1 |
| wake | model loading / verifying | slice 2 |
| oops | failure, corrupted | slice 2 |
| happy | download finished, one small hop | slice 4 |
| low | NOT built: no real memory signal | blocked |
| warm | NOT built: no thermal API | blocked |
Appears only: empty chat, loading, errors, onboarding, streaming avatar. Max one animation at a time. Test cost on the 4 GB phone before declaring animation done.

## 7. States (what the user sees; ModelStatus values come from the code, do not invent others)
| State | Source | Screen | Primary action |
|---|---|---|---|
| First run | onboarding not done | Onboarding | Continue |
| No model | `missing` | StateCard "Get your model" | Download (size shown) |
| Downloading | `downloading` | progress, speed, ETA | Cancel |
| Download interrupted | `error` after partial | StateCard, partial kept | Resume |
| Verifying | verify in progress | progress | Cancel |
| Unverified | `unverified` | StateCard | Verify existing file; ghost: Download again |
| Corrupted | `corrupted` | StateCard "File damaged, removed" | Download again |
| Loading | `notLoaded` | Pip wake. After 20 s: "Taking longer than usual" + Retry | Retry |
| Load failed | `loadFailed` | StateCard, chat history is safe | Retry; ghost: Settings |
| Ready, empty chat | `ready` | Pip idle + 4 suggestions | type |
| Generating | `ChatState.loading` | Stop, thinking then writing | Stop |
| Stopped reply | `Message.wasStopped` | InterruptedTag | Continue |
| Message not saved | persist failure | NotSavedTag | Retry |
| Failed switch | `ModelSwitchOutcome.failed` | dialog: previous model still active | OK |
| Switch refused | `refusedGenerating` | dialog: wait for the reply to finish | OK |
| Storage low | free space below threshold | warn banner (only when a download is about to start) | Free up |
NOT built until a real signal exists: Phone warm, out of memory (no OOM signal; `loadFailed` copy must not claim "not enough memory" unless the device check says so), download paused by network (treated as interrupted).

## 8. Content and language
No hardcoded user-visible strings. ARB files en + fr from day one, kirundi later. Sizes always come from the catalog formatter (Lite about 924 MB, Standard about 1.71 GB), never typed in copy. Errors never print raw exceptions, HTTP details or file paths in release builds.

## 9. Removed on purpose (dishonest or dead UI)
Attachment sheet "coming soon" items, thumbs up/down (log only), "Continue with Mock AI", fake acknowledgment header, regex bold parser (plain text until a markdown decision), language radio that does nothing (replaced by a working one), Debug Info path in release.

## 10. Process
Every UI task cites this file and lists the components it may touch. One slice at a time (FRONTEND_SPEC.md). Test first for logic, golden + widget test for every component in every state, tests at text scale 1.0 and 1.3, tap-target guideline, no new packages without approval, no business logic in widgets.
