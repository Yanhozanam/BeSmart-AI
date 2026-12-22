import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:be_smart_ai/widgets/pip.dart';

Widget _host(Widget child, {bool reduceMotion = false}) {
  return MaterialApp(
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
        child: Center(child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('Pip is drawn at the requested size in every state',
      (tester) async {
    for (final state in PipState.values) {
      await tester.pumpWidget(_host(Pip(state: state, size: 64)));
      expect(tester.getSize(find.byType(Pip)), const Size(64, 64));
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('idle Pip does not animate', (tester) async {
    await tester.pumpWidget(_host(const Pip()));
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('thinking and writing Pip animate', (tester) async {
    for (final state in [PipState.thinking, PipState.writing]) {
      await tester.pumpWidget(_host(Pip(state: state)));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isTrue, reason: '$state');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduce motion turns all Pip animation off', (tester) async {
    for (final state in PipState.values) {
      await tester.pumpWidget(_host(Pip(state: state), reduceMotion: true));
      await tester.pumpAndSettle();
      expect(tester.hasRunningAnimations, isFalse, reason: '$state');
    }
  });

  testWidgets('going back to idle stops the animation', (tester) async {
    await tester.pumpWidget(_host(const Pip(state: PipState.writing)));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpWidget(_host(const Pip()));
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('the semantics label is exposed when given', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(const Pip(semanticsLabel: 'Pip test')));
    expect(find.bySemanticsLabel('Pip test'), findsOneWidget);
    handle.dispose();
  });
}
