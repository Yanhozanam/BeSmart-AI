/// Answers "who/what are you?" style questions instantly, without the model.
///
/// It fires only when the WHOLE message is one of the known identity
/// questions (after dropping greetings and polite fillers; small typos are
/// allowed). Any other message, even one that contains the same words
/// ("Are you able to explain how an atom works?"), goes to the model.
///
/// Returned keys are resolved to text by ChatProvider:
///  - `pocketIdentity`: who/what are you, are you an AI/bot/human
///  - `biuIdentity`: who made/created/built you
///  - `notChatGPT`: are you ChatGPT/Gemini/Claude/Siri/...
class IdentityInterceptor {
  // Order only matters for ties; the closest match always wins.
  static final List<_IdentityRule> _rules = [
    _IdentityRule('biuIdentity', [
      'who made you',
      'who created you',
      'who built you',
      'who developed you',
      'who programmed you',
      'who designed you',
      'who is your creator',
      'who is your developer',
      'your creator',
      'your developer',
      'qui ta cree',
      'qui ta fait',
      'qui ta developpe',
      'qui ta programme',
      'qui est ton createur',
      'qui est ton developpeur',
    ]),
    _IdentityRule('notChatGPT', [
      'are you chatgpt',
      'are you chat gpt',
      'are you gpt',
      'are you gemini',
      'are you claude',
      'are you siri',
      'are you openai',
      'es tu chatgpt',
      'tu es chatgpt',
      'es tu gemini',
    ]),
    _IdentityRule('pocketIdentity', [
      'who are you',
      'what are you',
      'what is your name',
      'whats your name',
      'tell me about yourself',
      'introduce yourself',
      'what model are you',
      'which model are you',
      'what kind of ai are you',
      'what kind of ai is this',
      'what ai are you',
      'are you an ai',
      'are you a bot',
      'are you a robot',
      'are you a human',
      'are you a real person',
      'are you real',
      'qui es tu',
      'tu es qui',
      'tu es quoi',
      'quel est ton nom',
      'comment tu tappelles',
      'comment tappelles tu',
      'presente toi',
      'parle moi de toi',
      'es tu une ia',
      'tu es une ia',
      'es tu un robot',
      'tu es un robot',
      'es tu un humain',
      'es tu une vraie personne',
    ]),
  ];

  static const Set<String> _leadingFillers = {
    'hi', 'hey', 'hello', 'so', 'ok', 'okay', 'please', 'pls', 'hmm',
    'bonjour', 'salut', 'bonsoir', 'dis', 'moi', 'alors', 'coucou',
  };
  static const Set<String> _trailingFillers = {
    'exactly', 'really', 'then', 'again', 'please', 'pls', 'btw',
    'alors', 'donc', 'enfin', 'vraiment', 'exactement',
  };

  /// Returns the answer key, or null when the message is a normal question
  /// that must go to the AI model.
  String? intercept(String input) {
    final text = _stripFillers(_normalize(input));
    if (text.isEmpty) return null;

    String? bestKey;
    var bestDistance = 1 << 30;

    for (final rule in _rules) {
      for (final raw in rule.patterns) {
        final pattern = _normalize(raw);
        final allowed = _allowedTypos(pattern);
        // Quick reject: lengths too different to be within the allowed typos.
        if ((text.length - pattern.length).abs() > allowed) continue;
        final d = text == pattern ? 0 : _levenshtein(text, pattern);
        if (d <= allowed && d < bestDistance) {
          bestDistance = d;
          bestKey = rule.key;
        }
      }
    }
    return bestKey;
  }

  static int _allowedTypos(String pattern) {
    if (pattern.length <= 8) return 0;
    if (pattern.length <= 14) return 1;
    return 2;
  }

  static String _stripFillers(String text) {
    final words = text.split(' ').where((w) => w.isNotEmpty).toList();
    while (words.length > 1 && _leadingFillers.contains(words.first)) {
      words.removeAt(0);
    }
    while (words.length > 1 && _trailingFillers.contains(words.last)) {
      words.removeLast();
    }
    return words.join(' ');
  }

  /// Lowercase, remove accents and punctuation, join apostrophes
  /// ("what's" -> "whats"), turn hyphens into spaces, collapse spaces.
  static String _normalize(String input) {
    const from = 'àâäáãåçéèêëíìîïñóòôöõœúùûüýÿæ';
    const to = 'aaaaaaceeeeiiiinooooouuuuyyae';
    final b = StringBuffer();
    for (final rune in input.toLowerCase().runes) {
      final ch = String.fromCharCode(rune);
      final i = from.indexOf(ch);
      if (i >= 0) {
        b.write(to[i]);
      } else if (ch == "'" || ch == '’' || ch == '`') {
        // join: "what's" -> "whats"
      } else if (RegExp(r'[a-z0-9]').hasMatch(ch)) {
        b.write(ch);
      } else {
        b.write(' ');
      }
    }
    return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (j) => j);
    var curr = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
        var best = prev[j] + 1;
        if (curr[j - 1] + 1 < best) best = curr[j - 1] + 1;
        if (prev[j - 1] + cost < best) best = prev[j - 1] + cost;
        curr[j] = best;
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[b.length];
  }
}

class _IdentityRule {
  final String key;
  final List<String> patterns;
  const _IdentityRule(this.key, this.patterns);
}
