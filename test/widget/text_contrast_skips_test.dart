import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../screenshots/text_contrast_skips.dart';

void main() {
  RenderBox paragraph(WidgetTester tester, String text) =>
      tester.renderObject<RenderBox>(find.text(text));
  Rect drawn(WidgetTester tester, String text) =>
      tester.getRect(find.text(text));

  test('emoji alone are pictures, text with emoji is still text', () {
    expect(isEmojiOnly('🔥'), isTrue);
    expect(isEmojiOnly('👍🏽 ❤️'), isTrue);
    expect(isEmojiOnly('3 🔥'), isFalse);
    expect(isEmojiOnly('?'), isFalse);
  });

  testWidgets('text on a disabled button is skipped, an enabled one is not', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            const FilledButton(onPressed: null, child: Text('Off')),
            FilledButton(onPressed: () {}, child: const Text('On')),
          ],
        ),
      ),
    );
    expect(isInactive(paragraph(tester, 'Off')), isTrue);
    expect(isInactive(paragraph(tester, 'On')), isFalse);
    handle.dispose();
  });

  testWidgets('text under something drawn over it is covered', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            const Positioned(left: 0, top: 0, child: Text('Under')),
            const Positioned(left: 0, top: 100, child: Text('Clear')),
            Positioned(
              left: 0,
              top: 0,
              width: 20,
              height: 40,
              child: GestureDetector(
                onTap: () {},
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
    expect(
      isCovered(tester, paragraph(tester, 'Under'), drawn(tester, 'Under')),
      isTrue,
    );
    expect(
      isCovered(tester, paragraph(tester, 'Clear'), drawn(tester, 'Clear')),
      isFalse,
    );
  });
}
