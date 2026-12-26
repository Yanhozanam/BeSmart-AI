import 'dart:convert';

/// Placeholder that behaves like the current code (each piece decoded alone).
class Utf8Assembler {
  String add(List<int> bytes) => utf8.decode(bytes);
  String flush() => '';
}
