import 'package:flutter_test/flutter_test.dart';
import 'package:be_smart_ai/utils/simple_markdown.dart';

void main() {
  test('plain text is one paragraph', () {
    final b = SimpleMarkdown.parse('Hello world');
    expect(b.length, equals(1));
    expect(b[0].type == MdBlockType.paragraph, isTrue);
    expect(b[0].plainText, equals('Hello world'));
  });

  test('bold, italic and code inside a sentence', () {
    final s = SimpleMarkdown.parseInline('a **bold** b *it* c `code` d');
    expect(s.length, equals(7));
    expect(s[1].bold, isTrue);
    expect(s[1].text, equals('bold'));
    expect(s[3].italic, isTrue);
    expect(s[3].text, equals('it'));
    expect(s[5].code, isTrue);
    expect(s[5].text, equals('code'));
  });

  test('maths like 2*3*4 and 5 * 3 * 2 stays untouched', () {
    expect(SimpleMarkdown.parseInline('2*3*4').length, equals(1));
    expect(SimpleMarkdown.parseInline('5 * 3 * 2').length, equals(1));
    expect(SimpleMarkdown.parseInline('2*3*4')[0].text, equals('2*3*4'));
  });

  test('unclosed bold while streaming does not break', () {
    final s = SimpleMarkdown.parseInline('This is **half');
    expect(s.length, equals(1));
    expect(s[0].text, equals('This is **half'));
  });

  test('headings with level', () {
    final b = SimpleMarkdown.parse('## Photosynthesis');
    expect(b[0].type == MdBlockType.heading, isTrue);
    expect(b[0].level, equals(2));
    expect(b[0].plainText, equals('Photosynthesis'));
  });

  test('bullets with - and * and the bullet sign', () {
    final b = SimpleMarkdown.parse('- one\n* two\n\u2022 three');
    expect(b.length, equals(3));
    expect(b[0].type == MdBlockType.bullet, isTrue);
    expect(b[1].plainText, equals('two'));
    expect(b[2].plainText, equals('three'));
  });

  test('a line starting with **bold** is not a bullet', () {
    final b = SimpleMarkdown.parse('**Note:** be careful');
    expect(b.length, equals(1));
    expect(b[0].type == MdBlockType.paragraph, isTrue);
    expect(b[0].spans[0].bold, isTrue);
  });

  test('numbered lists keep their numbers', () {
    final b = SimpleMarkdown.parse('1. First\n2) Second\n10. Tenth');
    expect(b.length, equals(3));
    expect(b[0].marker, equals('1.'));
    expect(b[1].marker, equals('2.'));
    expect(b[2].marker, equals('10.'));
    expect(b[1].plainText, equals('Second'));
  });

  test('code block keeps lines and ignores markdown inside', () {
    final b = SimpleMarkdown.parse('Run:\n```python\nprint("**hi**")\nx = 2\n```\nDone');
    expect(b.length, equals(3));
    expect(b[1].type == MdBlockType.code, isTrue);
    expect(b[1].plainText, equals('print("**hi**")\nx = 2'));
    expect(b[2].plainText, equals('Done'));
  });

  test('unclosed code block (still streaming) shows the code so far', () {
    final b = SimpleMarkdown.parse('```\nlet a = 1');
    expect(b.length, equals(1));
    expect(b[0].type == MdBlockType.code, isTrue);
    expect(b[0].plainText, equals('let a = 1'));
  });

  test('blank line separates paragraphs, single newline stays inside', () {
    final b = SimpleMarkdown.parse('line one\nline two\n\nnext paragraph');
    expect(b.length, equals(2));
    expect(b[0].plainText, equals('line one\nline two'));
    expect(b[1].plainText, equals('next paragraph'));
  });

  test('quote and horizontal rule', () {
    final b = SimpleMarkdown.parse('> wise words\n\n---\n\nend');
    expect(b[0].type == MdBlockType.quote, isTrue);
    expect(b[1].type == MdBlockType.rule, isTrue);
    expect(b[2].plainText, equals('end'));
  });

  test('French text with accents and italic', () {
    final s = SimpleMarkdown.parseInline("L'\u00e9nergie est *conserv\u00e9e* toujours");
    expect(s.length, equals(3));
    expect(s[1].italic, isTrue);
    expect(s[1].text, equals('conserv\u00e9e'));
  });

  test('empty text gives no blocks', () {
    expect(SimpleMarkdown.parse('').length, equals(0));
  });
}
