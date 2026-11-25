import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/theme/app_tokens.dart';
import 'package:be_smart_ai/theme/graphite_theme.dart';

void main() {
  const tokens = AppTokens.graphite;
  final theme = buildGraphiteTheme();

  test('is a dark Material 3 theme with explicit graphite colours', () {
    expect(theme.useMaterial3, isTrue);
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, tokens.accent);
    expect(theme.colorScheme.onPrimary, tokens.onAccent);
    expect(theme.colorScheme.surface, tokens.bg);
    expect(theme.colorScheme.onSurface, tokens.text);
    expect(theme.colorScheme.error, tokens.danger);
    expect(theme.colorScheme.outline, tokens.borderStrong);
    expect(theme.scaffoldBackgroundColor, tokens.bg);
  });

  test('registers AppTokens as the theme extension', () {
    expect(theme.extension<AppTokens>(), same(tokens));
  });

  test('dialog, card and input surfaces come from the tokens', () {
    expect(theme.dialogTheme.backgroundColor, tokens.surface);
    expect(theme.cardTheme.color, tokens.surface);
    expect(theme.inputDecorationTheme.fillColor, tokens.surface);
    expect(theme.snackBarTheme.backgroundColor, tokens.surfaceAlt);
    expect(theme.appBarTheme.backgroundColor, tokens.bg);
    expect(theme.dividerColor, tokens.border);
  });

  test('primary, outline and ghost buttons use the token palette', () {
    final primary = theme.filledButtonTheme.style!;
    final outline = theme.outlinedButtonTheme.style!;
    final ghost = theme.textButtonTheme.style!;

    expect(
      primary.backgroundColor!.resolve(<WidgetState>{}),
      tokens.accent,
    );
    expect(
      primary.foregroundColor!.resolve(<WidgetState>{}),
      tokens.onAccent,
    );
    expect(
      outline.side!.resolve(<WidgetState>{})!.color,
      tokens.borderStrong,
    );
    expect(
      ghost.foregroundColor!.resolve(<WidgetState>{}),
      tokens.text,
    );
  });

  test('every button has a minimum height of at least 48', () {
    final styles = <ButtonStyle>[
      theme.filledButtonTheme.style!,
      theme.outlinedButtonTheme.style!,
      theme.textButtonTheme.style!,
    ];

    for (final style in styles) {
      final minimumSize = style.minimumSize!.resolve(<WidgetState>{});
      expect(minimumSize!.height, greaterThanOrEqualTo(48));
    }
  });

  test('text theme maps the Inter type scale onto the tokens', () {
    expect(theme.textTheme.bodyMedium!.fontFamily, 'Inter');
    expect(theme.textTheme.bodyMedium!.fontSize, 15);
    expect(theme.textTheme.bodyMedium!.color, tokens.text);
    expect(theme.textTheme.bodySmall!.color, tokens.textMuted);
    expect(theme.textTheme.headlineLarge!.fontSize, 26);
    expect(theme.textTheme.headlineLarge!.color, tokens.text);
  });

  test('the theme is not wired into the app yet', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final normalised = entity.path.replaceAll('\\', '/');
      if (normalised.endsWith('lib/theme/graphite_theme.dart')) {
        continue;
      }
      if (entity.readAsStringSync().contains('graphite_theme.dart')) {
        offenders.add(normalised);
      }
    }
    expect(offenders, isEmpty);
  });
}
