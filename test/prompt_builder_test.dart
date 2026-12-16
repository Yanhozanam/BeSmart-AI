import 'package:flutter_test/flutter_test.dart';
import 'package:be_smart_ai/services/prompt_builder.dart';

int _count(String text, String part) => part.allMatches(text).length;

String _build({
  PromptFormat format = PromptFormat.chatml,
  List<ChatTurn> history = const [],
  String user = 'What is gravity?',
  int context = 1024,
  int maxNew = 320,
}) {
  return PromptBuilder.build(
    format: format,
    systemPrompt: 'SYS',
    history: history,
    userMessage: user,
    contextTokens: context,
    maxNewTokens: maxNew,
  );
}

void main() {
  test('ChatML: newest question appears exactly once and answer tag is open', () {
    final p = _build(user: 'What is gravity?');
    expect(_count(p, 'What is gravity?'), equals(1));
    expect(p.startsWith('<|im_start|>system\nSYS<|im_end|>\n'), isTrue);
    expect(p.endsWith('<|im_start|>assistant\n'), isTrue);
  });

  test('Gemma: no literal <bos>, system merged into the first user turn', () {
    final p = _build(format: PromptFormat.gemma, user: 'Hello');
    expect(p.contains('<bos>'), isFalse);
    expect(_count(p, '<start_of_turn>user'), equals(1));
    expect(p.startsWith('<start_of_turn>user\nSYS\n\nHello<end_of_turn>\n'),
        isTrue);
    expect(p.endsWith('<start_of_turn>model\n'), isTrue);
  });

  test('Gemma: turns alternate and the question is not repeated', () {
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

  test('oldest history is dropped first when space is short', () {
    final history = [
      for (var i = 0; i < 30; i++) ...[
        ChatTurn(isUser: true, text: 'question number $i ' + 'x' * 80),
        ChatTurn(isUser: false, text: 'answer number $i ' + 'y' * 80),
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

  test('small contexts still produce a usable prompt', () {
    final p = _build(context: 256, maxNew: 150, user: 'Hi');
    expect(p.contains('Hi'), isTrue);
  });
}
