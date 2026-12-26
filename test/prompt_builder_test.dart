import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/services/prompt_builder.dart';

int _count(String text, String part) => part.allMatches(text).length;

String _build({
  PromptFormat format = PromptFormat.chatml,
  List<ChatTurn> history = const [],
  String user = 'What is gravity?',
  int context = 1024,
  int maxNew = 320,
  int? maxPromptChars,
}) {
  return PromptBuilder.build(
    format: format,
    systemPrompt: 'SYS',
    history: history,
    userMessage: user,
    contextTokens: context,
    maxNewTokens: maxNew,
    maxPromptChars: maxPromptChars,
  );
}

void main() {
  test('ChatML: the question appears once and the answer tag is open', () {
    final p = _build(user: 'What is gravity?');
    expect(_count(p, 'What is gravity?'), equals(1));
    expect(_count(p, 'SYS'), equals(1));
    expect(p.startsWith('<|im_start|>system\nSYS<|im_end|>\n'), isTrue);
    expect(p.endsWith('<|im_start|>assistant\n'), isTrue);
  });

  test('Gemma: no hand-written <bos>, system text merged into first turn', () {
    final p = _build(format: PromptFormat.gemma, user: 'Hello');
    expect(p.contains('<bos>'), isFalse);
    expect(_count(p, '<start_of_turn>user'), equals(1));
    expect(
      p.startsWith('<start_of_turn>user\nSYS\n\nHello<end_of_turn>\n'),
      isTrue,
    );
    expect(p.endsWith('<start_of_turn>model\n'), isTrue);
  });

  test('Gemma: turns alternate, order is kept, question not repeated', () {
    final p = _build(
      format: PromptFormat.gemma,
      history: const [
        ChatTurn(isUser: true, text: 'Q1'),
        ChatTurn(isUser: false, text: 'A1'),
      ],
      user: 'Q2',
    );
    expect(_count(p, '<start_of_turn>user'), equals(2));
    expect(_count(p, '<start_of_turn>model'), equals(2));
    expect(_count(p, 'Q2'), equals(1));
    expect(p.indexOf('Q1') < p.indexOf('A1'), isTrue);
    expect(p.indexOf('A1') < p.indexOf('Q2'), isTrue);
  });

  test('a huge message is shortened to fit the context', () {
    final huge = 'word ' * 5000; // 25,000 characters
    final p = _build(user: huge);
    final budget = PromptBuilder.promptBudgetChars(1024, 320);
    expect(p.length < budget + 120, isTrue);
    expect(p.contains('[...]'), isTrue);
  });

  test('a short message is never cut', () {
    final p = _build(user: 'Why is the sky blue?');
    expect(p.contains('[...]'), isFalse);
    expect(p.contains('Why is the sky blue?'), isTrue);
  });

  test('oldest history is dropped first when space is short', () {
    final history = [
      for (var i = 0; i < 30; i++) ...[
        ChatTurn(isUser: true, text: 'question number $i ${'x' * 80}'),
        ChatTurn(isUser: false, text: 'answer number $i ${'y' * 80}'),
      ],
    ];
    final p = _build(history: history, user: 'LAST');
    expect(p.contains('question number 29'), isTrue);
    expect(p.contains('question number 0 '), isFalse);
    expect(_count(p, 'LAST'), equals(1));
  });

  test('history never starts with an assistant turn', () {
    final p = _build(
      format: PromptFormat.gemma,
      history: const [
        ChatTurn(isUser: false, text: 'Orphan answer'),
        ChatTurn(isUser: true, text: 'Q1'),
        ChatTurn(isUser: false, text: 'A1'),
      ],
      user: 'Q2',
    );
    expect(p.contains('Orphan answer'), isFalse);
  });

  test('empty history entries are skipped', () {
    final p = _build(
      history: const [
        ChatTurn(isUser: true, text: '   '),
        ChatTurn(isUser: true, text: 'Q1'),
        ChatTurn(isUser: false, text: 'A1'),
      ],
      user: 'Q2',
    );
    expect(_count(p, '<|im_start|>user'), equals(2));
  });

  test('maxPromptChars can make the prompt smaller than the context budget', () {
    final history = [
      for (var i = 0; i < 40; i++) ...[
        ChatTurn(isUser: true, text: 'q$i ${'x' * 150}'),
        ChatTurn(isUser: false, text: 'a$i ${'y' * 150}'),
      ],
    ];
    final free = _build(history: history, context: 4096, maxNew: 512);
    final capped = _build(
      history: history,
      context: 4096,
      maxNew: 512,
      maxPromptChars: 3000,
    );
    expect(capped.length < free.length, isTrue);
    expect(capped.length < 3000 + 150, isTrue);
  });

  test('small contexts still produce a usable prompt', () {
    final p = _build(context: 256, maxNew: 150, user: 'Hi');
    expect(p.contains('Hi'), isTrue);
  });

  // Models use about one token for each digit or non-Latin character, and
  // about two for an emoji, so counting 3 characters per token is not safe.
  int tokens(String text) {
    var thirds = 0;
    for (final r in text.runes) {
      if (r > 0xFFFF) {
        thirds += 6;
      } else if ((r >= 0x30 && r <= 0x39) || r > 0x24F) {
        thirds += 3;
      } else {
        thirds += 1;
      }
    }
    return (thirds / 3).ceil();
  }

  final heavy = <String, String>{
    'digits': '1234567890' * 300,
    'emoji': '🙂' * 1500,
    'non-Latin': '数学' * 1500,
  };
  heavy.forEach((name, text) {
    test('a long paste of $name still fits the model memory', () {
      final p = _build(user: text);
      expect(tokens(p) + 320 <= 1024, isTrue);
    });
  });

  test('shortening never cuts an emoji in half', () {
    final p = _build(user: 'a${'🙂' * 1500}');
    expect(p.runes.any((r) => r >= 0xD800 && r <= 0xDFFF), isFalse);
  });
}
