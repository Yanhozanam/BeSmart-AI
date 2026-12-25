import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Colours come only from lib/theme/app_tokens.dart (slice 3).
void main() {
  test('lib has no AppColors and no Material Colors.* outside the tokens', () {
    final banned = RegExp(r'(?<![A-Za-z0-9_])(AppColors|Colors)\.');
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      final path = file.path.replaceAll('\\', '/');
      if (file is! File || !path.endsWith('.dart')) continue;
      if (path.endsWith('theme/app_tokens.dart')) continue;
      if (banned.hasMatch(file.readAsStringSync())) offenders.add(path);
    }
    expect(offenders, isEmpty);
  });
}
