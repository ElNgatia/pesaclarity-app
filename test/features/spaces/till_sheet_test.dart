// The till sheet keeps a paybill on the business's space, like a till.
// Synthetic numbers only.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/features/spaces/presentation/till_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

const _stall = Space(
  id: 'stall',
  name: 'Stall',
  kind: SpaceKind.business,
  tills: ['111222'],
  pochi: true,
);

/// The spaces kept in memory.
class _Spaces extends SpacesController {
  @override
  Future<List<Space>> build() async => [Space.personal, _stall];

  @override
  Future<void> setMoneyMarkers(
    String id, {
    required List<String> tills,
    required bool pochi,
    List<String>? paybills,
  }) async {
    state = AsyncData([
      for (final s in await future)
        s.id == id
            ? s.copyWith(tills: tills, paybills: paybills, pochi: pochi)
            : s,
    ]);
  }
}

void main() {
  testWidgets('a paybill typed in the sheet is kept on the space', (
    tester,
  ) async {
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          spacesProvider.overrideWith(_Spaces.new),
          activeSpaceProvider.overrideWithValue(_stall),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                container = ProviderScope.containerOf(context);
                return TextButton(
                  onPressed: () => showTillSheet(context, line: 'mpesa'),
                  child: const Text('open'),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('till-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('till-kind-paybill')).last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('till-number')), '400200');
    await tester.tap(find.byKey(const Key('till-save')));
    await tester.pumpAndSettle();

    final stall = container
        .read(spacesProvider)
        .requireValue
        .firstWhere((s) => s.id == 'stall');
    expect(stall.paybills, ['400200']);
    expect(stall.tills, ['111222']);
    expect(stall.pochi, isTrue);
    expect(find.byKey(const Key('till-save')), findsNothing);
  });
}
