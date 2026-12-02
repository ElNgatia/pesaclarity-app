import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart' show Category;
import 'package:pesaclarity/src/domain/budget/my_plan.dart';
import 'package:pesaclarity/src/domain/budget/until_next_money.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/forecast/cash_flow_forecast.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/income/application/income_providers.dart';
import 'package:pesaclarity/src/features/income/application/my_plan_providers.dart';
import 'package:pesaclarity/src/features/plan/application/plan_providers.dart';
import 'package:pesaclarity/src/features/plan/presentation/my_plan_screen.dart';
import 'package:pesaclarity/src/shared/widgets/amounts_hidden.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

class _FakeSettings extends MyPlanController {
  _FakeSettings(this.initial);

  final MyPlanSettings initial;
  final saved = <MyPlanSettings>[];

  @override
  Future<MyPlanSettings> build() async => initial;

  @override
  Future<void> save(MyPlanSettings settings) async {
    saved.add(settings);
    state = AsyncData(settings);
  }
}

final _today = CalendarDate(2026, 12, 2);

MyPlanView _view() => MyPlanView(
  moneyComesIn: MoneyComesIn(
    source: MoneyComesInSource.rhythm,
    next: CalendarDate(2026, 12, 25),
    gapDays: 30,
  ),
  learntPace: const SpendingPace(weekdayMinor: 260000, weekendMinor: 365000),
  usualDaily: const {1: 150000, 2: 50000},
  billCategoryIds: const {9},
  plan: UntilNextMoney.calculate(
    today: _today,
    basis: NextMoneyBasis.rhythm,
    onHandAtStartMinor: 10000000,
    billsMinor: 3150000,
    spentTodayMinor: 0,
    paceMinor: 290000,
    usualTodayMinor: 290000,
    historyDays: 90,
    nextMoney: CalendarDate(2026, 12, 25),
  ),
);

Category _category(int id, String name) => Category(
  id: id,
  name: name,
  type: CategoryType.expense,
  isDailySpending: false,
);

void main() {
  Future<_FakeSettings> open(
    WidgetTester tester, {
    MyPlanSettings settings = const MyPlanSettings(),
    bool hidden = false,
  }) async {
    final fake = _FakeSettings(settings);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 12, 2, 6)),
          myPlanProvider.overrideWith(() => fake),
          myPlanViewProvider.overrideWith((ref) async => _view()),
          planCategoriesProvider.overrideWith(
            (ref) => Stream.value([
              _category(1, 'Food'),
              _category(2, 'Transport'),
              _category(9, 'Rent'),
            ]),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: AmountsHidden(hidden: hidden, child: const MyPlanScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return fake;
  }

  testWidgets('shows the four settings and the daily amount', (tester) async {
    await open(tester);
    expect(find.text('Money comes in'), findsOneWidget);
    expect(find.text('25 Dec · Monthly'), findsOneWidget);
    expect(find.text('Make it last until'), findsOneWidget);
    expect(find.text('The day before money comes in'), findsOneWidget);
    expect(find.text('24 Dec'), findsOneWidget);
    expect(find.text('My daily pace'), findsOneWidget);
    expect(find.text('2,900'), findsOneWidget);
    // An average shows in whole shillings.
    expect(find.text('2,900.00'), findsNothing);
    expect(find.text('Protect first'), findsOneWidget);
    expect(find.text('You can spend a day'), findsOneWidget);
    expect(find.textContaining('23 days to 24 Dec'), findsOneWidget);
    expect(find.textContaining('KES 31,500 protected'), findsOneWidget);
    // 2,900 a day is over the daily amount, but 68,500 still lasts to
    // 25 Dec, past the last day: no warning.
    expect(find.textContaining("you'd run out on"), findsNothing);
  });

  testWidgets('hides amounts', (tester) async {
    await open(tester, hidden: true);
    expect(find.text('2,900'), findsNothing);
    expect(find.textContaining('31,500'), findsNothing);
  });

  testWidgets('sets an own pace in whole shillings', (tester) async {
    final fake = await open(tester);
    await tester.tap(find.byKey(const Key('my-plan-pace')));
    await tester.pumpAndSettle();
    expect(find.text('Weekdays 2,600 · weekends 3,650'), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-plan-pace-own')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '2000.50');
    await tester.tap(find.byKey(const Key('my-plan-pace-save')));
    await tester.pumpAndSettle();
    expect(find.text('Enter whole shillings, such as 2,000.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '2000');
    await tester.tap(find.byKey(const Key('my-plan-pace-save')));
    await tester.pumpAndSettle();
    expect(fake.saved.single.pace, PaceSource.own);
    expect(fake.saved.single.ownPaceMinor, 200000);
  });

  testWidgets('protects picked categories, bills always', (tester) async {
    final fake = await open(tester);
    await tester.tap(find.byKey(const Key('my-plan-protect')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('my-plan-protect-bills')), findsOneWidget);
    // Rent is a bill: not offered again.
    expect(find.byKey(const Key('my-plan-protect-9')), findsNothing);
    await tester.tap(find.byKey(const Key('my-plan-protect-1')));
    await tester.pumpAndSettle();
    // Bills 31,500 and 1,500 of food for 23 days.
    expect(find.text('KES 66,000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-plan-protect-save')));
    await tester.pumpAndSettle();
    expect(fake.saved.single.protectedCategoryIds, {1});
  });

  testWidgets('goes back to the day before money comes in', (tester) async {
    final fake = await open(
      tester,
      settings: MyPlanSettings(
        end: PlanEnd.pickedDate,
        endDate: CalendarDate(2026, 12, 20),
      ),
    );
    await tester.tap(find.byKey(const Key('my-plan-until')));
    await tester.pumpAndSettle();
    expect(find.text('20 Dec'), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-plan-until-before')));
    await tester.pumpAndSettle();
    expect(fake.saved.single.end, PlanEnd.beforeMoney);
  });
}
