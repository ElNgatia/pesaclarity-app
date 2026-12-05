import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/features/spaces/presentation/add_space_screen.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

void main() {
  Future<void> pump(WidgetTester tester) async {
    // Tall enough that the whole form is built.
    tester.view
      ..physicalSize = const Size(800, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: AppTheme.light, home: const AddSpaceScreen()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> addTill(WidgetTester tester, String number) async {
    await tester.tap(find.byKey(const Key('space-till-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('space-till-number')), number);
    await tester.tap(find.byKey(const Key('space-till-save')));
    await tester.pumpAndSettle();
  }

  testWidgets('a business adds and removes till numbers, shown masked', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Which money goes here?'), findsOneWidget);

    // Too short: the sheet stays and says why.
    await addTill(tester, '1234');
    expect(find.text('Enter 5 to 7 digits.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('space-till-number')),
      '512004',
    );
    await tester.tap(find.byKey(const Key('space-till-save')));
    await tester.pumpAndSettle();

    expect(find.text('Till 512 *** 4'), findsOneWidget);
    expect(find.textContaining('512004'), findsNothing);

    await tester.tap(find.byKey(const Key('space-till-remove-512004')));
    await tester.pumpAndSettle();
    expect(find.text('Till 512 *** 4'), findsNothing);
  });

  testWidgets('the Pochi switch turns on and off', (tester) async {
    await pump(tester);
    Switch pochi() => tester.widget<Switch>(
      find.descendant(
        of: find.byKey(const Key('space-pochi')),
        matching: find.byType(Switch),
      ),
    );
    expect(pochi().value, isFalse);
    await tester.tap(find.byKey(const Key('space-pochi')));
    await tester.pump();
    expect(pochi().value, isTrue);
  });

  testWidgets('other kinds do not ask about tills', (tester) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('space-kind-household')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('space-till-add')), findsNothing);
  });
}
