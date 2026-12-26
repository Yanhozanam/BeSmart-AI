/// Builds the text prompt sent to the on-device model.
///
/// Pure Dart (no Flutter imports) so it can be unit-tested quickly.
///
/// Guarantees:
///  * the newest user message appears exactly once (the caller passes only the
///    EARLIER turns as [history]);
///  * the prompt never grows past the model's memory (context): the newest
///    message is shortened if needed and the oldest turns are dropped first,
///    so a very long question can never make generation fail;
///  * Gemma has no "system" role, so the system text is merged into the first
///    user turn; no literal `<bos>` is written, because the engine already
///    adds the beginning-of-sequence token itself (writing it too gave Gemma
///    a double start token).
enum PromptFormat { chatml, gemma }

class ChatTurn {
  final bool isUser;
  final String text;
  const ChatTurn({required this.isUser, required this.text});
}

class PromptBuilder {
  /// Rough size of a token in characters. 3 is deliberately cautious: French
  /// and other accented text uses more tokens per character than English.
  static const int charsPerToken = 3;

  /// Space kept for the special tags (<|im_start|> etc.) around each turn.
  static const int _turnOverheadChars = 24;
  static const int _minPromptChars = 300;
  static const String _cutMark = '\n[...]\n';

  /// [maxPromptChars] optionally caps the prompt below what the context could
  /// hold (a long prompt also means a long wait before the first word).
  static String build({
    required PromptFormat format,
    required String systemPrompt,
    required List<ChatTurn> history,
    required String userMessage,
    required int contextTokens,
    required int maxNewTokens,
    int? maxPromptChars,
  }) {
    var budget = promptBudgetChars(contextTokens, maxNewTokens);
    if (maxPromptChars != null && maxPromptChars < budget) {
      budget = maxPromptChars < _minPromptChars ? _minPromptChars : maxPromptChars;
    }

    var remaining = budget - cost(systemPrompt) - (_turnOverheadChars * 2);
    if (remaining < 100) remaining = 100;

    // 1. The newest message always goes in (shortened if it is huge).
    final user = fitText(userMessage.trim(), remaining);
    remaining -= cost(user);

    // 2. Fill what is left with the most recent earlier turns.
    final picked = <ChatTurn>[];
    for (final turn in history.reversed) {
      final text = turn.text.trim();
      if (text.isEmpty) continue;
      final turnCost = cost(text) + _turnOverheadChars;
      if (turnCost > remaining) break;
      remaining -= turnCost;
      picked.add(ChatTurn(isUser: turn.isUser, text: text));
    }
    final turns = picked.reversed.toList();

    // A conversation must start with a user turn.
    while (turns.isNotEmpty && !turns.first.isUser) {
      turns.removeAt(0);
    }

    turns.add(ChatTurn(isUser: true, text: user));

    return format == PromptFormat.chatml
        ? _chatml(systemPrompt, turns)
        : _gemma(systemPrompt, turns);
  }

  /// Maximum prompt size (in characters) that leaves room for the answer.
  static int promptBudgetChars(int contextTokens, int maxNewTokens) {
    final tokens = contextTokens - maxNewTokens - 16;
    final chars = tokens * charsPerToken;
    return chars < _minPromptChars ? _minPromptChars : chars;
  }

  /// Size of [text] in budget units ([charsPerToken] units = one token).
  /// Letters of Latin languages cost 1. Digits and other scripts cost a whole
  /// token each, and emoji two, because models split them that finely.
  static int cost(String text) {
    var total = 0;
    for (final rune in text.runes) {
      total += _runeCost(rune);
    }
    return total;
  }

  static int _runeCost(int rune) {
    if (rune > 0xFFFF) return charsPerToken * 2;
    if ((rune >= 0x30 && rune <= 0x39) || rune > 0x24F) return charsPerToken;
    return 1;
  }

  /// Shortens [text] to a cost of at most [maxCost] by keeping its beginning
  /// and end. Works on whole characters, so an emoji is never cut in half.
  static String fitText(String text, int maxCost) {
    if (cost(text) <= maxCost) return text;
    final runes = text.runes.toList();
    var keep = maxCost - cost(_cutMark);
    if (keep < 0) keep = 0;
    var headLeft = (keep * 0.6).floor();
    var tailLeft = keep - headLeft;
    var head = 0;
    while (head < runes.length && _runeCost(runes[head]) <= headLeft) {
      headLeft -= _runeCost(runes[head]);
      head++;
    }
    var tail = runes.length;
    while (tail > head && _runeCost(runes[tail - 1]) <= tailLeft) {
      tailLeft -= _runeCost(runes[tail - 1]);
      tail--;
    }
    return String.fromCharCodes(runes.sublist(0, head)) +
        _cutMark +
        String.fromCharCodes(runes.sublist(tail));
  }

  static String _chatml(String system, List<ChatTurn> turns) {
    final b = StringBuffer();
    b.write('<|im_start|>system\n$system<|im_end|>\n');
    for (final t in turns) {
      b.write('<|im_start|>${t.isUser ? 'user' : 'assistant'}\n');
      b.write('${t.text}<|im_end|>\n');
    }
    b.write('<|im_start|>assistant\n');
    return b.toString();
  }

  static String _gemma(String system, List<ChatTurn> turns) {
    final b = StringBuffer();
    for (var i = 0; i < turns.length; i++) {
      final t = turns[i];
      b.write('<start_of_turn>${t.isUser ? 'user' : 'model'}\n');
      if (i == 0) b.write('$system\n\n');
      b.write('${t.text}<end_of_turn>\n');
    }
    b.write('<start_of_turn>model\n');
    return b.toString();
  }
}
