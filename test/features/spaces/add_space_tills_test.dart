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

  Future<void> addMarker(
    WidgetTester tester,
    String kind,
    String number,
  ) async {
    await tester.tap(find.byKey(const Key('space-marker-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('space-marker-kind-$kind')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('space-marker-number')),
      number,
    );
    await tester.tap(find.byKey(const Key('space-marker-save')));
    await tester.pumpAndSettle();
  }

  Future<void> remove(
    WidgetTester tester,
    String kind,
    String number, {
    bool confirm = true,
  }) async {
    await tester.tap(find.byKey(Key('space-$kind-remove-$number')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(Key('space-marker-remove-${confirm ? 'confirm' : 'cancel'}')),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a business adds a till and a paybill, shown masked', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Which money goes here?'), findsOneWidget);
    expect(find.text('+ Add a till or paybill'), findsOneWidget);

    await addMarker(tester, 'till', '512004');
    await addMarker(tester, 'paybill', '2470017');

    expect(find.text('Till 512 *** 4'), findsOneWidget);
    expect(find.text('Buy Goods payments'), findsOneWidget);
    expect(find.text('Paybill 247 *** 7'), findsOneWidget);
    expect(find.text('Paybill payments'), findsOneWidget);
    expect(find.textContaining('512004'), findsNothing);
  });

  testWidgets('the number must be 5 to 7 digits and not added yet', (
    tester,
  ) async {
    await pump(tester);
    await addMarker(tester, 'paybill', '1234');
    expect(find.text('Enter 5 to 7 digits.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('space-marker-number')),
      '2470017',
    );
    await tester.tap(find.byKey(const Key('space-marker-save')));
    await tester.pumpAndSettle();

    // The same paybill again is refused; as a till it is fine.
    await addMarker(tester, 'paybill', '2470017');
    expect(find.text('This paybill is added.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('space-marker-kind-till')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('space-marker-save')));
    await tester.pumpAndSettle();
    expect(find.text('Till 247 *** 7'), findsOneWidget);
    expect(find.text('Paybill 247 *** 7'), findsOneWidget);
  });

  testWidgets('removing a till or paybill asks first', (tester) async {
    await pump(tester);
    await addMarker(tester, 'till', '512004');
    await addMarker(tester, 'paybill', '2470017');

    await tester.tap(find.byKey(const Key('space-paybill-remove-2470017')));
    await tester.pumpAndSettle();
    expect(find.text('Remove Paybill 247 *** 7?'), findsOneWidget);
    expect(
      find.text(
        'New payments to it will stay in Personal. Payments already here '
        'stay here; you can move them by hand.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('space-marker-remove-cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Paybill 247 *** 7'), findsOneWidget);

    await remove(tester, 'paybill', '2470017');
    expect(find.text('Paybill 247 *** 7'), findsNothing);
    expect(find.text('Till 512 *** 4'), findsOneWidget);

    await remove(tester, 'till', '512004');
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
    expect(find.byKey(const Key('space-marker-add')), findsNothing);
  });
}
