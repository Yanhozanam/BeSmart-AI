import 'package:flutter/material.dart';

import '../theme/app_tokens.dart';
import 'pip.dart';

/// Full-screen state (design.md): Pip, a title, an explanation and actions.
/// It scrolls, so large text never overflows a small phone.
class StateCard extends StatelessWidget {
  final PipState pip;
  final String title;
  final Widget body;
  final List<Widget> children;

  const StateCard({
    super.key,
    required this.pip,
    required this.title,
    required this.body,
    this.children = const [],
  });

  @override
  Widget build(BuildContext context) {
    final tokens =
        Theme.of(context).extension<AppTokens>() ?? AppTokens.graphite;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Pip(state: pip, size: 96),
            const SizedBox(height: 24),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: tokens.text,
                fontSize: 24,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            body,
            const SizedBox(height: 24),
            ...children,
          ],
        ),
      ),
    );
  }
}
