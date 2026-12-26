import 'dart:convert';

import 'package:llamafu/src/utf8_assembler.dart';
import 'package:test/test.dart';

void main() {
  test('a character split across two pieces arrives whole', () {
    for (final ch in ['é', '€', '🙂']) {
      final bytes = utf8.encode(ch);
      for (var cut = 1; cut < bytes.length; cut++) {
        final a = Utf8Assembler();
        final out = a.add(bytes.sublist(0, cut)) + a.add(bytes.sublist(cut));
        expect(out + a.flush(), equals(ch));
      }
    }
  });

  test('complete text passes straight through', () {
    final a = Utf8Assembler();
    expect(a.add(utf8.encode('Bonjour 🙂')), equals('Bonjour 🙂'));
    expect(a.flush(), equals(''));
  });

  test('a broken ending never throws', () {
    final a = Utf8Assembler();
    expect(a.add(utf8.encode('ok🙂').sublist(0, 4)), equals('ok'));
    expect(a.flush().isNotEmpty, isTrue);
  });
}
