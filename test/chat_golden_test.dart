import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/l10n/app_localizations.dart';
import 'package:be_smart_ai/models/message.dart';
import 'package:be_smart_ai/theme/graphite_theme.dart';
import 'package:be_smart_ai/widgets/app_header.dart';
import 'package:be_smart_ai/widgets/composer.dart';
import 'package:be_smart_ai/widgets/empty_chat.dart';
import 'package:be_smart_ai/widgets/message_bubble.dart';
import 'package:be_smart_ai/widgets/pip.dart';
import 'package:be_smart_ai/widgets/state_card.dart';

import 'support/golden_harness.dart';

// Screenshot generator for design review. It runs only with --update-goldens
// (CI does this and uploads the pictures), so a normal `flutter test` skips it.

Message _m(String text,
        {bool user = false, bool stopped = false, bool saveFailed = false}) =>
    Message(
      id: text,
      content: text,
      isUser: user,
      timestamp: DateTime(2026, 1, 1),
      wasStopped: stopped,
      saveFailed: saveFailed,
    );

Widget _screen(Widget body, {String status = 'Lite · offline', String? blocked}) {
  return Scaffold(
    appBar: AppHeader(
      title: 'BeSmart',
      status: status,
      ready: blocked == null,
      onMenu: () {},
      onMore: () {},
    ),
    body: Column(
      children: [
        Expanded(child: body),
        Composer(
          controller: TextEditingController(),
          focusNode: FocusNode(),
          generating: false,
          blockedReason: blocked,
          onSend: () {},
          onStop: () {},
        ),
      ],
    ),
  );
}

Future<void> _shoot(
  WidgetTester tester,
  String name,
  Widget screen, {
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(
    goldenPhoneWidth * goldenDevicePixelRatio,
    goldenPhoneHeight * goldenDevicePixelRatio,
  );
  tester.view.devicePixelRatio = goldenDevicePixelRatio;
  addTearDown(tester.view.reset);
  await tester.runAsync(() async {
    await loadInterFonts();
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await icons.load();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: goldenBoundaryKey,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildGraphiteTheme(),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  expect(tester.takeException(), isNull);
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(goldenBoundaryKey),
  );
  final ui.Image image = (await tester.runAsync<ui.Image>(
    () => boundary.toImage(pixelRatio: goldenDevicePixelRatio),
  ))!;
  await expectLater(
    image,
    matchesGoldenFile(
      Directory.current.uri.resolve('test/goldens/chat_$name.png'),
    ),
  );
  await tester.pumpWidget(const SizedBox());
}

void main() {
  final conversation = ListView(
    children: [
      MessageBubble(message: _m('What is photosynthesis?', user: true)),
      MessageBubble(
        message: _m('Photosynthesis is how plants make food from light, '
            'water and carbon dioxide. They release oxygen.'),
        onRegenerate: () {},
      ),
      MessageBubble(
        message: _m('Explain it more simply', user: true, saveFailed: true),
        onRetrySave: () {},
      ),
      MessageBubble(
        message: _m('Plants use sunlight to', stopped: true),
        onContinue: () {},
        onRegenerate: () {},
      ),
    ],
  );

  testWidgets('screenshot: conversation', (tester) async {
    await _shoot(tester, 'conversation', _screen(conversation));
  }, skip: !autoUpdateGoldenFiles, tags: <String>['golden']);

  testWidgets('screenshot: empty chat in French', (tester) async {
    await _shoot(
      tester,
      'empty_fr',
      _screen(
        EmptyChat(
          greeting: 'Bonjour',
          subtitle: 'Comment puis-je vous aider ?',
          onPick: (_) {},
          suggestions: const [
            Suggestion(Icons.lightbulb_outline_rounded, 'Expliquer', ''),
            Suggestion(Icons.summarize_rounded, 'Résumer', ''),
            Suggestion(Icons.quiz_rounded, 'Quiz', ''),
            Suggestion(Icons.edit_note_rounded, 'Rédiger', ''),
          ],
        ),
        status: 'Lite · hors ligne',
      ),
      locale: const Locale('fr'),
    );
  }, skip: !autoUpdateGoldenFiles, tags: <String>['golden']);

  testWidgets('screenshot: model loading', (tester) async {
    await _shoot(
      tester,
      'loading',
      _screen(
        const SizedBox.expand(),
        status: 'Model not ready',
        blocked: 'Loading the model…',
      ),
    );
  }, skip: !autoUpdateGoldenFiles, tags: <String>['golden']);

  testWidgets('screenshot: slow startup', (tester) async {
    await _shoot(
      tester,
      'startup_slow',
      const Scaffold(
        body: StateCard(
          pip: PipState.wake,
          title: 'Loading model…',
          body: Text('Taking longer than usual'),
        ),
      ),
    );
  }, skip: !autoUpdateGoldenFiles, tags: <String>['golden']);

  testWidgets('screenshot: interrupted download', (tester) async {
    await _shoot(
      tester,
      'download_interrupted',
      Scaffold(
        body: StateCard(
          pip: PipState.oops,
          title: 'Setting up BeSmart',
          body: const Text('Download interrupted.\nTap Retry to try again.'),
          children: [
            FilledButton(onPressed: () {}, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }, skip: !autoUpdateGoldenFiles, tags: <String>['golden']);
}
