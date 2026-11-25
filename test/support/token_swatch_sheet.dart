import 'package:flutter/material.dart';

import 'package:be_smart_ai/theme/app_tokens.dart';

/// Test-only sheet that shows every colour token and every text style.
/// It must render without overflow at text scale 1.0 and 1.3.
class TokenSwatchSheet extends StatelessWidget {
  const TokenSwatchSheet({super.key});

  static const double _swatchWidth = 76;
  static const double _swatchHeight = 32;

  @override
  Widget build(BuildContext context) {
    const tokens = AppTokens.graphite;

    final swatches = <(String, Color)>[
      ('bg', tokens.bg),
      ('surface', tokens.surface),
      ('surfaceAlt', tokens.surfaceAlt),
      ('border', tokens.border),
      ('borderStrong', tokens.borderStrong),
      ('text', tokens.text),
      ('textMuted', tokens.textMuted),
      ('accent', tokens.accent),
      ('accentSoft', tokens.accentSoft),
      ('onAccent', tokens.onAccent),
      ('ok', tokens.ok),
      ('okSoft', tokens.okSoft),
      ('warn', tokens.warn),
      ('warnSoft', tokens.warnSoft),
      ('danger', tokens.danger),
      ('dangerSoft', tokens.dangerSoft),
    ];

    return ColoredBox(
      color: tokens.bg,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppTokens.spacing16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              'Graphite tokens',
              style: AppTokens.headline.copyWith(color: tokens.text),
            ),
            const SizedBox(height: AppTokens.spacing4),
            Text(
              'Slice 0A · AppTokens',
              style: AppTokens.caption.copyWith(color: tokens.textMuted),
            ),
            const SizedBox(height: AppTokens.spacing12),
            Text(
              'Colour tokens',
              style: AppTokens.title.copyWith(color: tokens.text),
            ),
            const SizedBox(height: AppTokens.spacing8),
            Wrap(
              spacing: AppTokens.spacing8,
              runSpacing: AppTokens.spacing8,
              children: <Widget>[
                for (final (String name, Color color) in swatches)
                  _Swatch(name: name, color: color),
              ],
            ),
            const SizedBox(height: AppTokens.spacing16),
            Text(
              'Type scale',
              style: AppTokens.title.copyWith(color: tokens.text),
            ),
            const SizedBox(height: AppTokens.spacing8),
            const _TypeRow(
              label: 'caption 12 / 400',
              style: AppTokens.caption,
            ),
            const _TypeRow(
              label: 'bodySmall 13 / 400',
              style: AppTokens.bodySmall,
            ),
            const _TypeRow(label: 'body 15 / 400', style: AppTokens.body),
            const _TypeRow(
              label: 'bodyLarge 16 / 500',
              style: AppTokens.bodyLarge,
            ),
            const _TypeRow(label: 'title 20 / 600', style: AppTokens.title),
            const _TypeRow(
              label: 'headline 26 / 600',
              style: AppTokens.headline,
            ),
            const _TypeRow(
              label: 'messageText 15 / 400 · 1.5',
              style: AppTokens.messageText,
            ),
          ],
        ),
      ),
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({required this.name, required this.color});

  final String name;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const tokens = AppTokens.graphite;
    return SizedBox(
      width: TokenSwatchSheet._swatchWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: TokenSwatchSheet._swatchWidth,
            height: TokenSwatchSheet._swatchHeight,
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: tokens.border),
              borderRadius: BorderRadius.circular(AppTokens.radiusChip),
            ),
          ),
          const SizedBox(height: AppTokens.spacing4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              name,
              maxLines: 1,
              style: AppTokens.caption.copyWith(
                color: tokens.text,
                fontSize: 11,
                height: 1.2,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _hex(color),
              maxLines: 1,
              style: AppTokens.caption.copyWith(
                color: tokens.textMuted,
                fontSize: 10,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _hex(Color color) {
    final String argb =
        color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();
    return '#${argb.substring(2)}';
  }
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({required this.label, required this.style});

  final String label;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    const tokens = AppTokens.graphite;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppTokens.spacing4),
      child: Text(label, style: style.copyWith(color: tokens.text)),
    );
  }
}
