import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/theme/app_tokens.dart';

/// Copied verbatim from docs/design.md section 2.
const Map<String, int> _designHex = <String, int>{
  'bg': 0xFF0B0B0C,
  'surface': 0xFF141416,
  'surfaceAlt': 0xFF1D1D20,
  'border': 0xFF2A2A2E,
  'borderStrong': 0xFF6A6A72,
  'text': 0xFFF2F2F3,
  'textMuted': 0xFF9A9AA1,
  'accent': 0xFFECECEE,
  'accentSoft': 0xFF26262A,
  'onAccent': 0xFF0B0B0C,
  'ok': 0xFF7BD8A4,
  'okSoft': 0xFF12261C,
  'warn': 0xFFF2B26B,
  'warnSoft': 0xFF2E2112,
  'danger': 0xFFFF7B7B,
  'dangerSoft': 0xFF301717,
};

Map<String, Color> _actualTokens() {
  const tokens = AppTokens.graphite;
  return <String, Color>{
    'bg': tokens.bg,
    'surface': tokens.surface,
    'surfaceAlt': tokens.surfaceAlt,
    'border': tokens.border,
    'borderStrong': tokens.borderStrong,
    'text': tokens.text,
    'textMuted': tokens.textMuted,
    'accent': tokens.accent,
    'accentSoft': tokens.accentSoft,
    'onAccent': tokens.onAccent,
    'ok': tokens.ok,
    'okSoft': tokens.okSoft,
    'warn': tokens.warn,
    'warnSoft': tokens.warnSoft,
    'danger': tokens.danger,
    'dangerSoft': tokens.dangerSoft,
  };
}

void main() {
  test('every AppTokens colour equals the design.md hex map', () {
    final actual = _actualTokens();

    expect(actual.keys.toSet(), _designHex.keys.toSet());
    _designHex.forEach((String name, int hex) {
      expect(
        actual[name]!.toARGB32(),
        hex,
        reason: '$name must be #${hex.toRadixString(16).toUpperCase()}',
      );
    });
  });

  test('only app_tokens.dart and the old app_colors.dart may hold raw colours',
      () {
    // app_colors.dart and app_theme.dart are the legacy theme, untouched in
    // Slice 0A and deleted in Slice 3. Every new theme file must stay clean.
    const allowed = <String>{
      'lib/theme/app_tokens.dart',
      'lib/theme/app_colors.dart',
      'lib/theme/app_theme.dart',
    };
    final colorLiteral = RegExp(r'\bColor\s*\(');
    final materialColors = RegExp(r'\bColors\.');
    final offenders = <String>[];

    for (final entity in Directory('lib/theme').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      final normalised = entity.path.replaceAll('\\', '/');
      if (allowed.contains(normalised)) {
        continue;
      }
      final source = entity.readAsStringSync();
      if (colorLiteral.hasMatch(source) || materialColors.hasMatch(source)) {
        offenders.add(normalised);
      }
    }

    expect(offenders, isEmpty);
  });
}
