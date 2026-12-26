import 'dart:convert';

/// Joins token pieces into text. A model may split one character (é, an emoji)
/// across two pieces, so an unfinished character is held for the next piece.
class Utf8Assembler {
  final List<int> _pending = <int>[];

  /// Returns the text that is complete so far (possibly empty).
  String add(List<int> bytes) {
    _pending.addAll(bytes);
    final end = _completeLength(_pending);
    if (end == 0) return '';
    final text = utf8.decode(_pending.sublist(0, end), allowMalformed: true);
    _pending.removeRange(0, end);
    return text;
  }

  /// Whatever is left when generation ends (never throws).
  String flush() {
    final text = utf8.decode(_pending, allowMalformed: true);
    _pending.clear();
    return text;
  }

  static int _completeLength(List<int> bytes) {
    for (var back = 1; back <= 3 && back <= bytes.length; back++) {
      final byte = bytes[bytes.length - back];
      if ((byte & 0xC0) == 0x80) continue; // continuation byte: look earlier
      final needed = byte >= 0xF0 ? 4 : (byte >= 0xE0 ? 3 : (byte >= 0xC0 ? 2 : 1));
      return needed > back ? bytes.length - back : bytes.length;
    }
    return bytes.length;
  }
}
