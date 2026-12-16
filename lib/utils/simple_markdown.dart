/// A small, forgiving Markdown parser for chat answers (pure Dart, no Flutter).
///
/// Supports: headings, bullet lists, numbered lists, quotes, horizontal rules,
/// code blocks (``` fences), and inline **bold**, *italic* and `code`.
///
/// It is built for STREAMING text: half-finished text (an unclosed ``` block,
/// an unclosed **) never throws; it simply shows what is there so far.
enum MdBlockType { paragraph, heading, bullet, numbered, quote, code, rule }

class MdSpan {
  final String text;
  final bool bold;
  final bool italic;
  final bool code;
  const MdSpan(this.text, {this.bold = false, this.italic = false, this.code = false});
}

class MdBlock {
  final MdBlockType type;
  final List<MdSpan> spans; // for code blocks: one plain span with the code
  final int level; // heading level 1-6
  final String marker; // numbered list marker, e.g. "3."
  const MdBlock(this.type, this.spans, {this.level = 0, this.marker = ''});

  String get plainText => spans.map((s) => s.text).join();
}

class SimpleMarkdown {
  static final RegExp _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*)$');
  static final RegExp _bullet = RegExp(r'^\s*[-*\u2022]\s+(.*)$');
  static final RegExp _numbered = RegExp(r'^\s*(\d{1,3})[.)]\s+(.*)$');
  static final RegExp _quote = RegExp(r'^\s*>\s?(.*)$');
  static final RegExp _rule = RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$');

  // Parsing again on every screen rebuild would waste battery on old messages.
  static final Map<String, List<MdBlock>> _cache = <String, List<MdBlock>>{};
  static const int _cacheLimit = 80;

  static List<MdBlock> parse(String text) {
    final cached = _cache[text];
    if (cached != null) return cached;
    final blocks = _parseUncached(text);
    if (_cache.length >= _cacheLimit) {
      _cache.remove(_cache.keys.first);
    }
    _cache[text] = blocks;
    return blocks;
  }

  static List<MdBlock> _parseUncached(String text) {
    final lines = text.replaceAll('\r\n', '\n').split('\n');
    final blocks = <MdBlock>[];
    final paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      blocks.add(MdBlock(MdBlockType.paragraph, parseInline(paragraph.join('\n'))));
      paragraph.clear();
    }

    var i = 0;
    while (i < lines.length) {
      final line = lines[i];
      final trimmed = line.trim();

      // Code fence (also works while the closing ``` has not arrived yet).
      if (trimmed.startsWith('```')) {
        flushParagraph();
        final code = <String>[];
        i++;
        while (i < lines.length && !lines[i].trim().startsWith('```')) {
          code.add(lines[i]);
          i++;
        }
        i++; // skip the closing fence (if any)
        blocks.add(MdBlock(MdBlockType.code, [MdSpan(code.join('\n'), code: true)]));
        continue;
      }

      if (trimmed.isEmpty) {
        flushParagraph();
        i++;
        continue;
      }

      if (_rule.hasMatch(line)) {
        flushParagraph();
        blocks.add(const MdBlock(MdBlockType.rule, []));
        i++;
        continue;
      }

      final h = _heading.firstMatch(line);
      if (h != null) {
        flushParagraph();
        blocks.add(MdBlock(MdBlockType.heading, parseInline(h.group(2)!.trim()),
            level: h.group(1)!.length));
        i++;
        continue;
      }

      final b = _bullet.firstMatch(line);
      if (b != null) {
        flushParagraph();
        blocks.add(MdBlock(MdBlockType.bullet, parseInline(b.group(1)!)));
        i++;
        continue;
      }

      final n = _numbered.firstMatch(line);
      if (n != null) {
        flushParagraph();
        blocks.add(MdBlock(MdBlockType.numbered, parseInline(n.group(2)!),
            marker: '${n.group(1)}.'));
        i++;
        continue;
      }

      final q = _quote.firstMatch(line);
      if (q != null) {
        flushParagraph();
        blocks.add(MdBlock(MdBlockType.quote, parseInline(q.group(1)!)));
        i++;
        continue;
      }

      paragraph.add(line.trimRight());
      i++;
    }
    flushParagraph();
    return blocks;
  }

  /// Inline formatting: `code`, **bold**, *italic*.
  static List<MdSpan> parseInline(String text) {
    final spans = <MdSpan>[];
    final buf = StringBuffer();

    void flush() {
      if (buf.isEmpty) return;
      spans.add(MdSpan(buf.toString()));
      buf.clear();
    }

    var i = 0;
    while (i < text.length) {
      final c = text[i];

      if (c == '`') {
        final end = text.indexOf('`', i + 1);
        if (end > i + 1) {
          flush();
          spans.add(MdSpan(text.substring(i + 1, end), code: true));
          i = end + 1;
          continue;
        }
      }

      if (c == '*' && i + 1 < text.length && text[i + 1] == '*') {
        final end = text.indexOf('**', i + 2);
        if (end > i + 2) {
          flush();
          spans.add(MdSpan(text.substring(i + 2, end), bold: true));
          i = end + 2;
          continue;
        }
      }

      if (c == '*' && i + 1 < text.length && text[i + 1] != '*' && text[i + 1] != ' ') {
        // Italic only at word boundaries, so maths like 2*3*4 stays untouched.
        final before = i == 0 ? ' ' : text[i - 1];
        if (!_isWordChar(before)) {
          final end = _findItalicEnd(text, i + 1);
          if (end > i + 1) {
            flush();
            spans.add(MdSpan(text.substring(i + 1, end), italic: true));
            i = end + 1;
            continue;
          }
        }
      }

      buf.write(c);
      i++;
    }
    flush();
    return spans;
  }

  static int _findItalicEnd(String text, int from) {
    var j = from;
    while (j < text.length) {
      final c = text[j];
      if (c == '\n') return -1;
      if (c == '*' && text[j - 1] != ' ' && text[j - 1] != '*') {
        final next = j + 1 < text.length ? text[j + 1] : ' ';
        if (next != '*' && !_isWordChar(next)) return j;
      }
      j++;
    }
    return -1;
  }

  static bool _isWordChar(String c) => RegExp(r'[A-Za-z0-9\u00C0-\u024F]').hasMatch(c);
}
