import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/theme/app_tokens.dart';

void main() {
  group('AppTokens', () {
    test('graphite exposes every colour token', () {
      const tokens = AppTokens.graphite;
      expect(tokens.bg, isNotNull);
      expect(tokens.surface, isNotNull);
      expect(tokens.surfaceAlt, isNotNull);
      expect(tokens.border, isNotNull);
      expect(tokens.borderStrong, isNotNull);
      expect(tokens.text, isNotNull);
      expect(tokens.textMuted, isNotNull);
      expect(tokens.accent, isNotNull);
      expect(tokens.accentSoft, isNotNull);
      expect(tokens.onAccent, isNotNull);
      expect(tokens.ok, isNotNull);
      expect(tokens.okSoft, isNotNull);
      expect(tokens.warn, isNotNull);
      expect(tokens.warnSoft, isNotNull);
      expect(tokens.danger, isNotNull);
      expect(tokens.dangerSoft, isNotNull);
    });

    test('copyWith replaces only the requested token', () {
      const original = AppTokens.graphite;
      final changed = original.copyWith(bg: Colors.white);

      expect(changed.bg, Colors.white);
      expect(changed.surface, original.surface);
      expect(changed.text, original.text);
      expect(changed.danger, original.danger);
    });

    test('lerp interpolates colours and keeps t=0 and t=1 exact', () {
      const start = AppTokens.graphite;
      final end = start.copyWith(bg: Colors.white);

      expect(start.lerp(end, 0).bg, start.bg);
      expect(start.lerp(end, 1).bg, Colors.white);

      final midpoint = start.lerp(end, 0.5).bg;
      final expected = Color.lerp(start.bg, Colors.white, 0.5);
      expect(midpoint, expected);
    });

    test('spacing constants match the design scale', () {
      expect(AppTokens.spacing4, 4);
      expect(AppTokens.spacing8, 8);
      expect(AppTokens.spacing12, 12);
      expect(AppTokens.spacing16, 16);
      expect(AppTokens.spacing20, 20);
      expect(AppTokens.spacing24, 24);
    });

    test('radius constants match the design shapes', () {
      expect(AppTokens.radiusChip, 10);
      expect(AppTokens.radiusCard, 16);
      expect(AppTokens.radiusBubble, 18);
      expect(AppTokens.radiusInput, 26);
      expect(AppTokens.radiusSheet, 26);
      expect(AppTokens.radiusButton, 14);
    });

    test('text styles use Inter with the design sizes and line heights', () {
      final styles = <TextStyle>[
        AppTokens.caption,
        AppTokens.bodySmall,
        AppTokens.body,
        AppTokens.bodyLarge,
        AppTokens.title,
        AppTokens.headline,
        AppTokens.messageText,
      ];

      for (final style in styles) {
        expect(style.fontFamily, 'Inter');
      }

      expect(AppTokens.caption.fontSize, 12);
      expect(AppTokens.bodySmall.fontSize, 13);
      expect(AppTokens.body.fontSize, 15);
      expect(AppTokens.bodyLarge.fontSize, 16);
      expect(AppTokens.title.fontSize, 20);
      expect(AppTokens.headline.fontSize, 26);
      expect(AppTokens.messageText.fontSize, 15);

      expect(AppTokens.caption.height, 1.4);
      expect(AppTokens.bodySmall.height, 1.4);
      expect(AppTokens.body.height, 1.4);
      expect(AppTokens.bodyLarge.height, 1.4);
      expect(AppTokens.title.height, 1.4);
      expect(AppTokens.headline.height, 1.4);
      expect(AppTokens.messageText.height, 1.5);

      expect(AppTokens.caption.fontWeight, FontWeight.w400);
      expect(AppTokens.bodySmall.fontWeight, FontWeight.w400);
      expect(AppTokens.body.fontWeight, FontWeight.w400);
      expect(AppTokens.bodyLarge.fontWeight, FontWeight.w500);
      expect(AppTokens.title.fontWeight, FontWeight.w600);
      expect(AppTokens.headline.fontWeight, FontWeight.w600);
      expect(AppTokens.messageText.fontWeight, FontWeight.w400);
    });
  });
}
