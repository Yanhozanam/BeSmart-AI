import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Archived code must stay out of the app: nothing in lib/ may reference it,
/// and the analyzer must not check the archive.
void main() {
  const archived = <String>[
    'asset_extractor.dart',
    'app_colors_extension.dart',
  ];
  const archivedSymbols = <String>['AssetExtractor', 'AppColorsExtension'];

  test('nothing in lib references archived code', () {
    final offenders = <String>[];
    final names = RegExp(archived.map(RegExp.escape).join('|'));
    final symbols = RegExp(archivedSymbols.join('|'));

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || path.startsWith('lib/l10n/')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final trimmed = lines[i].trimLeft();
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
        if (names.hasMatch(lines[i]) || symbols.hasMatch(lines[i])) {
          offenders.add('$path:${i + 1} ${lines[i].trim()}');
        }
      }
    }

    expect(offenders, isEmpty,
        reason: 'import the live code instead of the archived copy:\n'
            '${offenders.join('\n')}');
  });

  test('the archived copies exist outside lib and are excluded from analysis',
      () {
    for (final name in archived) {
      final matches = Directory('archive')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.replaceAll('\\', '/').endsWith('/$name'))
          .toList();
      expect(matches, hasLength(1), reason: '$name should be archived once');
      expect(matches.single.path.replaceAll('\\', '/'), startsWith('archive/'));
    }

    final options = File('analysis_options.yaml').readAsStringSync();
    expect(options, contains('archive/**'),
        reason: 'the analyzer must not compile archived code');
  });
}
