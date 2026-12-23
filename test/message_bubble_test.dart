import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/widgets/app_header.dart';
import 'package:be_smart_ai/widgets/message_bubble.dart';
import 'package:be_smart_ai/widgets/pip.dart';

Message _msg({
  String content = 'Hello there',
  bool isUser = false,
  bool isStreaming = false,
  bool wasStopped = false,
  bool saveFailed = false,
}) {
  return Message(
    id: '1',
    content: content,
    isUser: isUser,
    timestamp: DateTime(2026, 1, 1),
    isStreaming: isStreaming,
    wasStopped: wasStopped,
    saveFailed: saveFailed,
  );
}

Widget _host(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  testWidgets('assistant reply is plain text with Copy, no invented header',
      (tester) async {
    await tester.pumpWidget(_host(MessageBubble(message: _msg())));
    expect(find.text('Hello there'), findsOneWidget);
    expect(find.byIcon(Icons.copy_rounded), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsNothing);
    expect(find.byIcon(Icons.thumb_up_rounded), findsNothing);
    expect(find.byType(Pip), findsNothing);
  });

  testWidgets('Regenerate appears only when a callback is given',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(MessageBubble(message: _msg(), onRegenerate: () => taps++)),
    );
    await tester.tap(find.byIcon(Icons.refresh_rounded));
    expect(taps, 1);
  });

  testWidgets('a streaming reply shows Pip and no actions', (tester) async {
    await tester.pumpWidget(
      _host(MessageBubble(message: _msg(isStreaming: true))),
    );
    expect(find.byType(Pip), findsOneWidget);
    expect(find.byIcon(Icons.copy_rounded), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a stopped reply offers Continue and Regenerate',
      (tester) async {
    var continued = 0;
    await tester.pumpWidget(
      _host(
        MessageBubble(
          message: _msg(wasStopped: true),
          onContinue: () => continued++,
          onRegenerate: () {},
        ),
      ),
    );
    expect(find.text('Stopped'), findsOneWidget);
    expect(find.text('Regenerate'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    expect(continued, 1);
  });

  testWidgets('a message that was not saved offers Retry', (tester) async {
    var retried = 0;
    await tester.pumpWidget(
      _host(
        MessageBubble(
          message: _msg(isUser: true, saveFailed: true),
          onRetrySave: () => retried++,
        ),
      ),
    );
    expect(find.text('Not saved'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retried, 1);
  });

  testWidgets('tags are translated to French', (tester) async {
    await tester.pumpWidget(
      _host(
        MessageBubble(message: _msg(wasStopped: true, saveFailed: true)),
        locale: const Locale('fr'),
      ),
    );
    expect(find.text('Interrompu'), findsOneWidget);
    expect(find.text('Non enregistré'), findsOneWidget);
  });

  testWidgets('the header shows the title and the status line',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppHeader(
            title: 'BeSmart',
            status: 'Lite offline',
            ready: true,
            onMenu: () {},
            onMore: () {},
          ),
        ),
      ),
    );
    expect(find.text('BeSmart'), findsOneWidget);
    expect(find.text('Lite offline'), findsOneWidget);
  });
}
