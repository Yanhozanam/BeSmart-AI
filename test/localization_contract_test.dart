import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final root = Directory.current;
  final englishArb = jsonDecode(
    File('${root.path}/lib/l10n/app_en.arb').readAsStringSync(),
  ) as Map<String, dynamic>;
  final frenchArb = jsonDecode(
    File('${root.path}/lib/l10n/app_fr.arb').readAsStringSync(),
  ) as Map<String, dynamic>;

  test('English and French ARB keys and placeholders match', () {
    final englishKeys =
        englishArb.keys.where((key) => !key.startsWith('@')).toSet();
    final frenchKeys =
        frenchArb.keys.where((key) => !key.startsWith('@')).toSet();
    expect(frenchKeys, englishKeys);

    final placeholderPattern = RegExp(r'\{([A-Za-z][A-Za-z0-9_]*)\}');
    for (final key in englishKeys) {
      final englishValue = englishArb[key];
      final frenchValue = frenchArb[key];
      if (englishValue is! String || frenchValue is! String) continue;
      final englishPlaceholders = placeholderPattern
          .allMatches(englishValue)
          .map((match) => match.group(1)!)
          .toSet();
      final frenchPlaceholders = placeholderPattern
          .allMatches(frenchValue)
          .map((match) => match.group(1)!)
          .toSet();
      expect(frenchPlaceholders, englishPlaceholders, reason: key);
      expect(
        (englishArb['@$key'] as Map<String, dynamic>?)?['placeholders']
                ?.keys
                .toSet() ??
            <String>{},
        englishPlaceholders,
        reason: '$key English metadata',
      );
      expect(
        (frenchArb['@$key'] as Map<String, dynamic>?)?['placeholders']
                ?.keys
                .toSet() ??
            <String>{},
        frenchPlaceholders,
        reason: '$key French metadata',
      );
    }
  });

  test('every French string is marked as an agent draft for native review', () {
    final frenchKeys = frenchArb.keys.where((key) => !key.startsWith('@'));
    for (final key in frenchKeys) {
      final metadata = frenchArb['@$key'] as Map<String, dynamic>?;
      expect(
        metadata?['description'],
        startsWith('Drafted by agent, needs native review.'),
        reason: key,
      );
    }
  });

  test('screens and widgets contain no literal Text, hint, or tooltip copy',
      () {
    final sourceRoots = <Directory>[
      Directory('${root.path}/lib/screens'),
      Directory('${root.path}/lib/widgets'),
    ];
    final literalPatterns = <RegExp>[
      RegExp(r'''Text\s*\(\s*(?:const\s+)?(['"])([^'"]+)\1'''),
      RegExp(r'''(?:hintText|tooltip)\s*:\s*(['"])([^'"]*)\1'''),
    ];

    // No current exception is justified: debug detail labels and screen copy
    // also come from ARB values. Add a path and line only if a debug-only label
    // is intentionally exempted in a future assignment.
    const allowlist = <String>{};
    final violations = <String>[];
    for (final directory in sourceRoots) {
      for (final entity in directory.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        for (final pattern in literalPatterns) {
          for (final match in pattern.allMatches(source)) {
            final line =
                '\n'.allMatches(source.substring(0, match.start)).length + 1;
            final relative = entity.path.substring(root.path.length + 1);
            final entry = '$relative:$line';
            if (!allowlist.contains(entry)) violations.add(entry);
          }
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });
}
