import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_tokens.dart';

/// The one "clear chat" confirmation, used by the chat and settings screens.
Future<void> showClearChatDialog(
  BuildContext context, {
  required String title,
  required String message,
  required VoidCallback onConfirm,
}) {
  final l10n = AppLocalizations.of(context)!;
  return showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      backgroundColor: AppTokens.cSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(title, style: const TextStyle(color: AppTokens.cText)),
      content: Text(
        message,
        style: const TextStyle(color: AppTokens.cTextMuted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(
            l10n.chatCancel,
            style: const TextStyle(color: AppTokens.cTextMuted),
          ),
        ),
        TextButton(
          onPressed: () {
            onConfirm();
            Navigator.pop(dialog);
          },
          child: Text(
            l10n.chatClear,
            style: const TextStyle(color: AppTokens.cDanger),
          ),
        ),
      ],
    ),
  );
}
