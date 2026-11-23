# agents.md: rules for AI coding agents working on PocketAI

## What this is
Flutter app, offline AI assistant. Provider for state, Hive for storage, Dart FFI to the llamafu native wrapper, pinned llama.cpp. Production path: `lib/services/llm_service.dart` -> `Llamafu` (packages/llamafu). No cloud.

## Repo map (UI-relevant)
- `lib/main.dart`: startup, provider setup, root route switch (`_AppEntry`).
- `lib/screens/`: onboarding, download, chat, settings.
- `lib/widgets/`: message_bubble, typing_indicator.
- `lib/theme/`: app_colors.dart (to be replaced by AppTokens), app_theme.dart.
- `lib/providers/`: ChatProvider, ModelProvider. `lib/services/`: ModelManager (singleton, owns model lifecycle), ModelService, LLM service, storage.
- `lib/config/model_config.dart`: the ONLY place for model names, sizes, URLs, hashes.
- `lib/l10n/`: ARB + generated AppLocalizations (en, fr).
- `packages/llamafu`, native C++: DO NOT TOUCH in UI work.

## Hard rules
1. One assignment at a time. Do exactly what it lists. Stop at the end and report.
2. Allowed paths are listed in each assignment. Anything else is forbidden.
3. Logic changes: test first, show it RED, then GREEN, then a mutation check. UI changes: widget test + golden for every state.
4. No new dependencies without written owner approval.
5. Never commit to main. Commits on the working branch only. No push, force, reset, history rewrite unless the assignment says so.
6. Every claim needs evidence (command output, file:line). Label inference as inference. Host tests are not Android evidence; never claim Android behaviour.
7. No business logic in widgets. Widgets read provider state and call provider methods.
8. No hardcoded colours, user-visible strings, or model sizes in widgets.
9. Do not invent states or features. Follow design.md; if it is missing something, stop and ask.
10. Gates after every item: `flutter test` (root), `flutter test` in packages/llamafu, `flutter analyze` (no new warnings), `git diff --stat` for forbidden paths must be empty.
11. Report format: per item: what changed, RED evidence, GREEN evidence, mutation result, commit hash, what remains unverified.

## Model status (single source of truth)
`ModelStatus`: missing, notLoaded, unverified, downloading, ready, loadFailed, corrupted, error. `ModelManager` owns it. UI never decides trust, hashes, sizes or switching rules.
