import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';
import '../models/message.dart';
import '../theme/app_tokens.dart';
import 'pip.dart';
import 'reply_tags.dart';

/// One chat message (design.md section 5): the user on the right in a bubble,
/// the assistant on the left as plain text with no invented header.
class MessageBubble extends StatelessWidget {
  final Message message;

  /// Null unless this is the last reply.
  final VoidCallback? onRegenerate;
  final VoidCallback? onContinue;
  final VoidCallback? onRetrySave;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const MessageBubble({
    super.key,
    required this.message,
    this.onRegenerate,
    this.onContinue,
    this.onRetrySave,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppTokens.spacing16,
        vertical: AppTokens.spacing8,
      ),
      child: message.isUser
          ? _user(context, tokens)
          : _assistant(context, tokens),
    );
  }

  Widget _user(BuildContext context, AppTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        GestureDetector(
          onLongPress: (onEdit == null && onDelete == null)
              ? null
              : () => _showActions(context, tokens),
          child: Container(
            margin: const EdgeInsets.only(left: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: tokens.surfaceAlt,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Text(
              message.content,
              style: TextStyle(color: tokens.text, fontSize: 15, height: 1.4),
            ),
          ),
        ),
        if (message.saveFailed) NotSavedTag(onRetry: onRetrySave),
      ],
    );
  }

  Widget _assistant(BuildContext context, AppTokens tokens) {
    final streaming = message.isStreaming;
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (streaming) ...[
          Row(
            children: [
              Pip(
                state: message.content.isEmpty
                    ? PipState.thinking
                    : PipState.writing,
              ),
              if (message.content.isEmpty) ...[
                const SizedBox(width: AppTokens.spacing8),
                Text(
                  l10n.chatThinking,
                  style: TextStyle(color: tokens.textMuted, fontSize: 13),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppTokens.spacing8),
        ],
        if (message.content.isNotEmpty)
          Text(
            message.content,
            style: TextStyle(color: tokens.text, fontSize: 15, height: 1.55),
          ),
        if (message.wasStopped && !streaming)
          InterruptedTag(
            onContinue: onContinue,
            onRegenerate: onRegenerate,
          ),
        if (message.saveFailed) NotSavedTag(onRetry: onRetrySave),
        if (!streaming)
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.copy_rounded, size: 18),
                color: tokens.textMuted,
                tooltip: l10n.chatCopy,
                onPressed: () => _copy(context),
              ),
              // A stopped reply already offers Regenerate in its tag.
              if (onRegenerate != null && !message.wasStopped)
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  color: tokens.textMuted,
                  tooltip: l10n.chatRegenerate,
                  onPressed: onRegenerate,
                ),
            ],
          ),
      ],
    );
  }

  void _copy(BuildContext context) {
    Clipboard.setData(ClipboardData(text: message.content));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(AppLocalizations.of(context)!.chatCopiedToClipboard),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  void _showActions(BuildContext context, AppTokens tokens) {
    final l10n = AppLocalizations.of(context)!;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surface,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onEdit != null)
              ListTile(
                leading: Icon(Icons.edit_rounded, color: tokens.text),
                title: Text(l10n.chatEditMessage),
                onTap: () {
                  Navigator.pop(sheet);
                  onEdit!();
                },
              ),
            if (onDelete != null)
              ListTile(
                leading:
                    Icon(Icons.delete_outline_rounded, color: tokens.danger),
                title: Text(l10n.chatDelete),
                onTap: () {
                  Navigator.pop(sheet);
                  _confirmDelete(context, tokens);
                },
              ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(BuildContext context, AppTokens tokens) {
    final l10n = AppLocalizations.of(context)!;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l10n.chatDeleteMessage),
        content: Text(l10n.chatDeleteMessageContent),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(l10n.chatCancel),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(dialog);
              onDelete?.call();
            },
            child: Text(l10n.chatDelete, style: TextStyle(color: tokens.danger)),
          ),
        ],
      ),
    );
  }
}
