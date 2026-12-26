import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/providers/chat_provider.dart';
import 'package:be_smart_ai/providers/model_provider.dart';
import 'package:be_smart_ai/screens/chat_screen.dart';

import 'support/app_fakes.dart';

void main() {
  testWidgets('New Chat asks first, and Cancel keeps the history',
      (tester) async {
    final storage = FakeStorageService();
    await storage.addMessage(
      Message(
        id: '1',
        content: 'Keep me',
        isUser: true,
        timestamp: DateTime(2026),
      ),
    );
    final chat = ChatProvider(storage: storage);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ChatProvider>.value(value: chat),
          ChangeNotifierProvider(create: (_) => ModelProvider()),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ChatScreen(),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New Chat'));
    await tester.pumpAndSettle();

    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(chat.messages.length, 1);
    expect(storage.persisted.length, 1);
  });
}
