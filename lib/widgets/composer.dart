import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_tokens.dart';

/// Message field with one round button: Send, or Stop while generating.
class Composer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool generating;
  final VoidCallback onSend;
  final VoidCallback onStop;

  const Composer({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.generating,
    required this.onSend,
    required this.onStop,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    final l10n = AppLocalizations.of(context)!;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 140),
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  enabled: !generating,
                  minLines: 1,
                  maxLines: null,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  style: TextStyle(color: tokens.text),
                  decoration: InputDecoration(
                    hintText: generating
                        ? l10n.chatThinking
                        : l10n.chatAskAnything,
                    hintStyle: TextStyle(color: tokens.textMuted),
                    filled: true,
                    fillColor: tokens.surface,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(24),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppTokens.spacing8),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                final canSend = value.text.trim().isNotEmpty;
                return SizedBox(
                  width: 48,
                  height: 48,
                  child: IconButton.filled(
                    tooltip: generating
                        ? l10n.chatStopGenerating
                        : l10n.chatSend,
                    onPressed: generating
                        ? onStop
                        : (canSend ? onSend : null),
                    icon: Icon(
                      generating
                          ? Icons.stop_rounded
                          : Icons.arrow_upward_rounded,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
