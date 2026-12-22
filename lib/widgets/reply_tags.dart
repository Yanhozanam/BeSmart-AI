import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_tokens.dart';

/// Shown under a reply that was cut short (design.md section 5).
class InterruptedTag extends StatelessWidget {
  final VoidCallback? onContinue;
  final VoidCallback? onRegenerate;

  const InterruptedTag({super.key, this.onContinue, this.onRegenerate});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppTokens.spacing8,
      children: [
        Text(
          l10n.chatStopped,
          style: TextStyle(color: tokens.warn, fontSize: 13),
        ),
        if (onContinue != null)
          TextButton(onPressed: onContinue, child: Text(l10n.chatContinue)),
        if (onRegenerate != null)
          TextButton(onPressed: onRegenerate, child: Text(l10n.chatRegenerate)),
      ],
    );
  }
}

/// Shown under a message that could not be written to storage.
class NotSavedTag extends StatelessWidget {
  final VoidCallback? onRetry;

  const NotSavedTag({super.key, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: AppTokens.spacing8,
      children: [
        Text(
          l10n.chatNotSaved,
          style: TextStyle(color: tokens.danger, fontSize: 13),
        ),
        if (onRetry != null)
          TextButton(onPressed: onRetry, child: Text(l10n.chatRetry)),
      ],
    );
  }
}
