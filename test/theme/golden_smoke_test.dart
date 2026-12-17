import 'package:flutter_test/flutter_test.dart';

import '../support/golden_harness.dart';
import '../support/token_swatch_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadInterFonts);

  for (final double scale in <double>[1.0, 1.3]) {
    // Tagged: the images were drawn on Windows, so CI (Linux) skips them with
    // --exclude-tags golden. They still run on your own computer.
    testWidgets('token swatch sheet renders at text scale $scale',
        (WidgetTester tester) async {
      await pumpGraphiteGolden(
        tester,
        const TokenSwatchSheet(),
        name: 'token_swatch_sheet',
        textScale: scale,
      );
    }, tags: <String>['golden']);
  }
}
