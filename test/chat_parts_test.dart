import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/widgets/composer.dart';
import 'package:be_smart_ai/widgets/empty_chat.dart';
import 'package:be_smart_ai/widgets/model_banner.dart';

Widget _host(Widget child) {
  return MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  Widget composer(
    TextEditingController c, {
    bool generating = false,
    VoidCallback? onSend,
    VoidCallback? onStop,
  }) {
    return _host(
      Composer(
        controller: c,
        focusNode: FocusNode(),
        generating: generating,
        onSend: onSend ?? () {},
        onStop: onStop ?? () {},
      ),
    );
  }

  testWidgets('Send works only when there is text', (tester) async {
    final c = TextEditingController();
    var sent = 0;
    await tester.pumpWidget(composer(c, onSend: () => sent++));
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    expect(sent, 0);
    await tester.enterText(find.byType(TextField), 'Hello');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    expect(sent, 1);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
  });

  testWidgets('while generating, the button stops', (tester) async {
    var stopped = 0;
    await tester.pumpWidget(
      composer(TextEditingController(),
          generating: true, onStop: () => stopped++),
    );
    await tester.tap(find.byIcon(Icons.stop_rounded));
    expect(stopped, 1);
  });

  testWidgets('the banner runs its one action', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(
        ModelBanner(
          icon: Icons.error_outline,
          title: 'Title',
          message: 'Line',
          actionLabel: 'Fix',
          onAction: () => taps++,
        ),
      ),
    );
    await tester.tap(find.text('Fix'));
    expect(taps, 1);
  });

  testWidgets('a suggestion hands over its prompt', (tester) async {
    String? picked;
    await tester.pumpWidget(
      _host(
        EmptyChat(
          greeting: 'Hi',
          subtitle: 'How can I help?',
          suggestions: const [Suggestion(Icons.quiz_rounded, 'Quiz', 'Quiz me')],
          onPick: (p) => picked = p,
        ),
      ),
    );
    await tester.tap(find.text('Quiz'));
    expect(picked, 'Quiz me');
  });

  testWidgets('while the model loads, typing and sending are locked',
      (tester) async {
    var sent = 0;
    await tester.pumpWidget(
      _host(
        Composer(
          controller: TextEditingController(text: 'Hello'),
          focusNode: FocusNode(),
          generating: false,
          blockedReason: 'Loading the model',
          onSend: () => sent++,
          onStop: () {},
        ),
      ),
    );
    expect(find.text('Loading the model'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    expect(sent, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('composer meets tap size and label guidelines', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(composer(TextEditingController(text: 'Hi')));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    handle.dispose();
  });
}
