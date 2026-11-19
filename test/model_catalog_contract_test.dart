import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/config/model_config.dart';
import 'package:be_smart_ai/services/model_service.dart' as svc;
import 'package:be_smart_ai/utils/size_formatter.dart';

/// Model sizes may only be defined in the catalog and rendered by the
/// formatter. Everything else must reference them.
void main() {
  test('model sizes live only in the catalog and its one formatter', () {
    const allowed = <String>{
      'lib/config/model_config.dart',
      'lib/utils/size_formatter.dart',
    };
    // lib/l10n/*.dart is generated from the .arb files, not hand-written code.
    bool skip(String path) =>
        allowed.contains(path) || path.startsWith('lib/l10n/');

    // Any literal that encodes one of the real model sizes.
    final hardcodedSize = RegExp(
      r'\b(924455968|1708582752|1600000000|2000000000|924|925|3170|3\.17|3\.2)\b',
    );
    // A quoted string that spells out a size (e.g. '924 MB', '~3 GB').
    // Requirement strings ('4 GB+ RAM') and rates ('MB/s') are not model sizes.
    final quotedSize = RegExp(r'''(['"])([^'"]*\d[\d.]*\s?(?:MB|GB)[^'"]*)''');
    // Hand-rolled byte-to-MB/GB arithmetic.
    final manualFormat = RegExp(r'/\s*(?:1048576|1000000|1073741824)\s*\)');

    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (!path.endsWith('.dart') || skip(path)) continue;

      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final trimmed = line.trimLeft();
        // Comments are documentation, not displayed strings.
        if (trimmed.startsWith('//') || trimmed.startsWith('*')) continue;
        final where = '$path:${i + 1}';
        if (hardcodedSize.hasMatch(line)) {
          offenders.add('$where (literal) ${line.trim()}');
          continue;
        }
        for (final match in quotedSize.allMatches(line)) {
          final text = match.group(2)!;
          if (text.contains('+') || text.contains('/s')) continue;
          offenders.add('$where (quoted size) ${line.trim()}');
          break;
        }
        if (manualFormat.hasMatch(line) &&
            !line.contains('PerSec') &&
            !line.contains('per second')) {
          offenders.add('$where (manual format) ${line.trim()}');
        }
      }
    }

    expect(
      offenders,
      isEmpty,
      reason: 'Use ModelConfig.expectedSizeBytesForTier/displaySizeForTier '
          'and formatModelSize instead of new size literals:\n'
          '${offenders.join('\n')}',
    );
  });

  test('each tier is pinned to an immutable commit with a 64-hex digest', () {
    final revisions = <ModelTier, String>{
      ModelTier.lite: ModelConfig.liteRevision,
      ModelTier.standard: ModelConfig.stdRevision,
    };
    final sha = RegExp(r'^[0-9a-f]{64}$');
    final commit = RegExp(r'^[0-9a-f]{40}$');

    for (final tier in ModelTier.values) {
      final revision = revisions[tier]!;
      expect(commit.hasMatch(revision), isTrue,
          reason: 'tier $tier must pin a full 40-hex commit, got "$revision"');

      final url = ModelConfig.downloadUrlForTier(tier);
      expect(url, contains('/resolve/$revision/'),
          reason: 'tier $tier must use the immutable resolve/<commit>/ form');
      expect(url, isNot(contains('/resolve/main/')),
          reason: 'main moves; a pinned commit does not');
      expect(url, endsWith('/${ModelConfig.fileNameForTier(tier)}'));

      final digest = ModelConfig.sha256ForTier(tier);
      expect(sha.hasMatch(digest), isTrue,
          reason: 'tier $tier sha256 must be 64 lowercase hex characters, '
              'got "$digest"');
      expect(ModelConfig.expectedSizeBytesForTier(tier), greaterThan(0));
    }
  });

  test('the displayed size is the formatter applied to the catalog bytes', () {
    // Values verified with HTTP HEAD Content-Length on both download URLs.
    const expected = <ModelTier, String>{
      ModelTier.lite: '924 MB',
      ModelTier.standard: '1.71 GB',
    };

    for (final tier in ModelTier.values) {
      final bytes = ModelConfig.expectedSizeBytesForTier(tier);
      expect(formatModelSize(bytes), expected[tier], reason: 'tier $tier');
      expect(ModelConfig.displaySizeForTier(tier), expected[tier]);
      expect(svc.ModelInfo(tier: tier).label, contains(expected[tier]!));
      expect(svc.ModelInfo(tier: tier).sizeMB, (bytes / 1000000).floor());
    }

    expect(ModelConfig.liteExpectedSizeBytes, 924455968);
    expect(ModelConfig.stdExpectedSizeBytes, 1708582752);
  });
}
