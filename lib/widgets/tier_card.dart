import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';

/// The one model card used by both onboarding and settings.
class TierCard extends StatelessWidget {
  final IconData icon;
  final String name;
  final String sizeLine;
  final String description;
  final String ram;
  final String storage;

  /// "Recommended" or "Active"; null shows no badge.
  final String? badge;
  final bool selected;
  final VoidCallback onTap;

  const TierCard({
    super.key,
    required this.icon,
    required this.name,
    required this.sizeLine,
    required this.description,
    required this.ram,
    required this.storage,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    final muted = TextStyle(color: tokens.textMuted, fontSize: 12);

    Widget need(IconData needIcon, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(needIcon, size: 14, color: tokens.textMuted),
            const SizedBox(width: 4),
            Text(text, style: muted),
          ],
        );

    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? tokens.surfaceAlt : tokens.surface,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: selected ? tokens.text : tokens.surfaceAlt,
                width: selected ? 2 : 1,
              ),
            ),
            child: Row(
              children: [
                Icon(icon, color: tokens.textMuted, size: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            name,
                            style: TextStyle(
                              color: tokens.text,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (badge != null)
                            Text(
                              badge!,
                              style: TextStyle(
                                color: tokens.ok,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        sizeLine,
                        style: TextStyle(color: tokens.text, fontSize: 13),
                      ),
                      const SizedBox(height: 4),
                      Text(description, style: muted),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          need(Icons.memory_rounded, ram),
                          need(Icons.storage_rounded, storage),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected ? tokens.text : tokens.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
