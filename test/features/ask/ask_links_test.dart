import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/app.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/repositories/goals_repository.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/ask/application/ask_providers.dart';
import 'package:pesaclarity/src/features/ask/model/ask_model_controller.dart';
import 'package:pesaclarity/src/routing/app_router.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';

import '../../helpers/test_app.dart';
import '../../screenshots/personal_records.dart';

// The link under an Ask answer ("See all 35 ›") goes to the tab it names:
// Ask sits outside the tabs, so it never opens a second copy of one.

/// The made-up salaried person's records, with four goals so Goals has
/// more than an answer shows.
Future<void> _start(WidgetTester tester) async {
  final db = openTestDatabase();
  await tester.runAsync(() async {
    await PersonalRecords(db).seed();
    final goals = DriftGoalsRepository(db);
    await goals.add(
      name: 'New phone',
      targetMinor: 4000000,
      targetDate: CalendarDate(2027, 2, 28),
    );
    await goals.add(
      name: 'Holiday at the coast',
      targetMinor: 6000000,
      targetDate: CalendarDate(2027, 8, 31),
    );
    await DriftOnboardingRepository(db).markComplete();
  });
  tester.view.physicalSize = const Size(720, 1480);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    db: db,
    overrides: [
      clockProvider.overrideWithValue(() => personalNow),
      askReaderRuntimeOpenerProvider.overrideWithValue(null),
      askWriterRuntimeOpenerProvider.overrideWithValue(null),
      askModelGeneratorProvider.overrideWithValue(null),
    ],
  );
}

Future<void> _ask(WidgetTester tester, String question) async {
  await tester.tap(find.byKey(const Key('home-ask')));
  await settleFrames(tester);
  await tester.enterText(find.byKey(const Key('ask-input')), question);
  await tester.tap(find.byKey(const Key('ask-send')));
  await settleFrames(tester);
}

/// Follows the answer's link, and says where it led.
Future<String> _follow(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('ask-see-all')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('ask-see-all')));
  await settleFrames(tester);
  final router = ProviderScope.containerOf(
    tester.element(find.byType(PesaClarityApp)),
  ).read(appRouterProvider);
  return router.routerDelegate.currentConfiguration.uri.path;
}

void main() {
  for (final (question, tab) in [
    ('Show my biggest payments this month', AppRoutes.activity),
    ('Where does my money go this month?', AppRoutes.insights),
    ('Bills coming up', AppRoutes.plan),
    ('How are my goals going?', AppRoutes.goals),
  ]) {
    testAppWidgets('"$question": its link opens $tab', (tester) async {
      await _start(tester);
      await _ask(tester, question);

      expect(await _follow(tester), tab);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('ask-input')), findsNothing);
    });
  }

  testAppWidgets('the biggest payment is named as one, and listed', (
    tester,
  ) async {
    await _start(tester);
    await _ask(tester, 'Show my biggest payments this month');

    expect(find.text('Biggest payment · November 2026'), findsOneWidget);
    expect(find.text('Spending · November 2026'), findsNothing);
    expect(find.textContaining('The biggest was to Achieng Otieno'), findsOne);
    // The biggest one is in the list under it.
    expect(find.text('Achieng Otieno'), findsOneWidget);
  });
}
