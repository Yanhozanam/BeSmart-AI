import 'package:flutter_test/flutter_test.dart';
import 'package:be_smart_ai/services/identity_interceptor.dart';

void main() {
  final interceptor = IdentityInterceptor();

  group('normal questions go to the AI model', () {
    const normal = [
      'Are you able to explain how an atom works?',
      'Who is the author of this book, and are you sure about it?',
      'What are your tips for studying chemistry?',
      'What are you supposed to do when a function returns null?',
      'Can you help me write an essay? Are you good at French?',
      'Who made the first telephone? Are you sure?',
      'Who created the theory of relativity?',
      'Who are you studying for?',
      'What is the capital of Burundi?',
      'Explain photosynthesis in simple words',
      'Qui a ecrit ce livre ?',
    ];
    for (final q in normal) {
      test(q, () => expect(interceptor.intercept(q), isNull));
    }
  });

  group('identity questions get the right answer key', () {
    const cases = <String, String>{
      'Who are you?': 'pocketIdentity',
      'hey, who are you?': 'pocketIdentity',
      'whoo are you': 'pocketIdentity',
      'What is your name?': 'pocketIdentity',
      "What's your name": 'pocketIdentity',
      'Tell me about yourself': 'pocketIdentity',
      'who made you': 'creatorIdentity',
      'Who created you?': 'creatorIdentity',
      'are you chatgpt?': 'notChatGPT',
      'Are you an AI?': 'isAI',
      'are you a human': 'isAI',
      'Qui es-tu ?': 'pocketIdentity',
      "Salut, comment tu t'appelles ?": 'pocketIdentity',
      "Qui t'a créé ?": 'creatorIdentity',
      'Es-tu une IA ?': 'isAI',
    };
    cases.forEach((q, key) {
      test(q, () => expect(interceptor.intercept(q), equals(key)));
    });
  });

  test('empty text is ignored', () {
    expect(interceptor.intercept(''), isNull);
    expect(interceptor.intercept('   '), isNull);
  });
}
