import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import 'pip.dart';

class Suggestion {
  final IconData icon;
  final String label;
  final String prompt;

  const Suggestion(this.icon, this.label, this.prompt);
}

/// Empty chat: Pip, a greeting and four suggestions. Scrolls at large text.
class EmptyChat extends StatelessWidget {
  final String greeting;
  final String subtitle;
  final List<Suggestion> suggestions;
  final ValueChanged<String> onPick;

  const EmptyChat({
    super.key,
    required this.greeting,
    required this.subtitle,
    required this.suggestions,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            const Pip(size: 72),
            const SizedBox(height: 16),
            Text(
              greeting,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: tokens.text,
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.textMuted, fontSize: 15),
            ),
            const SizedBox(height: 24),
            for (final s in suggestions)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Material(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(16),
                  child: ListTile(
                    leading: Icon(s.icon, color: tokens.textMuted),
                    title: Text(s.label, style: TextStyle(color: tokens.text)),
                    onTap: () => onPick(s.prompt),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
