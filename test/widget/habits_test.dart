import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/habits/habit_settings.dart';
import 'package:pesaclarity/src/domain/habits/no_spend_days.dart';
import 'package:pesaclarity/src/domain/habits/week_check_in.dart';
import 'package:pesaclarity/src/domain/habits/within_daily_amount.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_schedule.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/habits/application/habits_providers.dart';
import 'package:pesaclarity/src/features/habits/presentation/habits_home_cards.dart';
import 'package:pesaclarity/src/features/habits/presentation/within_daily_amount_widgets.dart';
import 'package:pesaclarity/src/features/insights/application/insights_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../domain/fixtures.dart';
import '../helpers/fake_reminders.dart';
import '../helpers/test_app.dart';

/// Sunday 22 November 2026.
final _sunday = CalendarDate(2026, 11, 22);

/// Mon 1,240; Tue none; Wed 380; Thu 2,100; Fri a KPLC bill; Sat none.
/// Every day of November has KES 1,000; Tuesday 17 November went over
/// with KES 1,480, and a freeze earned earlier kept the run going.
WithinDailyAmount _within(CalendarDate today) => WithinDailyAmount.of(
  today: today,
  from: CalendarDate(2026, 11, 1),
  spent: {CalendarDate(2026, 11, 17): kes(1480), CalendarDate(2026, 11, 18): 0},
  amounts: {for (var d = 1; d <= 30; d++) CalendarDate(2026, 11, d): kes(1000)},
);

NoSpendDays _week(CalendarDate today) => NoSpendDays.of(
  [
    entry(at: eat(2026, 11, 16), amount: kes(1240)),
    entry(at: eat(2026, 11, 18), amount: kes(380)),
    entry(at: eat(2026, 11, 19), amount: kes(2100)),
    entry(at: eat(2026, 11, 20), amount: kes(1800), categoryId: 9),
  ],
  today: today,
  historyFrom: CalendarDate(2026, 11, 1),
  scheduledCategoryIds: {9},
);

final _week3 = WeekCheckIn(
  start: CalendarDate(2026, 11, 16),
  end: _sunday,
  spentMinor: 370000,
  lastWeekMinor: 780000,
  noSpendDays: 3,
  noSpendBestThisMonth: true,
  mostChanged: (categoryId: 1, changeMinor: -300000),
  aboveUsual: (categoryId: 2, changeMinor: 190000),
  usualMinor: 150000,
);

Future<void> _pumpCards(
  WidgetTester tester, {
  required AppDatabase db,
  required NoSpendDays days,
  WeekCheckIn? week,
  WithinDailyAmount? within,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        noSpendDaysProvider.overrideWith((ref) async => days),
        withinDailyAmountProvider.overrideWith(
          (ref) async => within ?? _within(_sunday),
        ),
        weekCheckInProvider.overrideWith((ref) async => week),
        categoryNamesProvider.overrideWith(
          (ref) => Stream.value(const {1: 'Eating out', 2: 'Transport'}),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [SundayCheckInCard(), WithinDailyAmountCard()],
            ),
          ),
        ),
      ),
    ),
  );
  await settleFrames(tester);
}

void main() {
  testAppWidgets('the daily amount card opens the run, week and month', (
    tester,
  ) async {
    final db = openTestDatabase();
    await _pumpCards(tester, db: db, days: _week(_sunday));
    expect(find.text('20 days within your daily amount'), findsOneWidget);
    expect(find.text('20 of 21 this month · ❄️ 1 freeze'), findsOneWidget);
    expect(
      _said(
        '20-day streak within your daily amount. '
        '20 of 21 this month · 1 freeze held.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('home-within')));
    await tester.pumpAndSettle();
    expect(_said('20-day streak within your daily amount'), findsOneWidget);
    // Tuesday went over: a freeze kept the run, and it still counts as over.
    expect(_said('Tue: over, kept by a freeze'), findsOneWidget);
    expect(_said('Sun: today'), findsOneWidget);
    expect(_said('Wed: within'), findsNWidgets(2));
    expect(find.text('❄️ 1 freeze · hold up to 2'), findsOneWidget);
    expect(find.text('None'), findsNothing);
    expect(find.text('20 of 21'), findsOneWidget);
    expect(find.text('No-spend days this month'), findsOneWidget);
    expect(find.byKey(const Key('within-run-ended')), findsNothing);
  });

  testAppWidgets('a run of 0 is faded and says today can start one', (
    tester,
  ) async {
    final db = openTestDatabase();
    final within = WithinDailyAmount.of(
      today: _sunday,
      from: CalendarDate(2026, 11, 1),
      spent: {CalendarDate(2026, 11, 21): kes(1480)},
      amounts: {
        for (var d = 16; d <= 30; d++) CalendarDate(2026, 11, d): kes(1000),
      },
    );
    await _pumpCards(tester, db: db, days: _week(_sunday), within: within);
    expect(find.text('0 days within your daily amount'), findsOneWidget);
    expect(
      find.text('5 of 6 this month · today can start a run'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('home-within')));
    await tester.pumpAndSettle();
    expect(find.text('Your 5-day run ended on Saturday'), findsOneWidget);
    expect(
      find.text('Some days cost more. Longest this month: 5 days.'),
      findsOneWidget,
    );
    // The 7-day milestone was never reached by the run now.
    expect(find.byKey(const Key('within-milestone')), findsNothing);
  });

  testAppWidgets('the morning after a freeze, a note says so once', (
    tester,
  ) async {
    final db = openTestDatabase();
    final within = WithinDailyAmount.of(
      today: _sunday,
      from: CalendarDate(2026, 11, 1),
      spent: {CalendarDate(2026, 11, 21): kes(1480)},
      amounts: {
        for (var d = 1; d <= 30; d++) CalendarDate(2026, 11, d): kes(1000),
      },
    );
    await _pumpCards(tester, db: db, days: _week(_sunday), within: within);
    await tester.pump();
    expect(
      find.text('❄️ A freeze kept your 20-day run going.'),
      findsOneWidget,
    );
    // No Undo: there is nothing to undo.
    expect(find.text('Undo'), findsNothing);
    final noted = await tester.runAsync(
      () =>
          DriftAppSettingsRepository(db)
              .readJson(FreezeNotedController.settingsKey),
    );
    expect(noted, {'day': '2026-11-21'});
  });

  testAppWidgets('a milestone shows once', (tester) async {
    final db = openTestDatabase();
    final within = WithinDailyAmount.of(
      today: _sunday,
      from: CalendarDate(2026, 11, 1),
      spent: const {},
      amounts: {
        for (var d = 10; d <= 30; d++) CalendarDate(2026, 11, d): kes(1000),
      },
    );
    await _pumpCards(tester, db: db, days: _week(_sunday), within: within);
    await tester.tap(find.byKey(const Key('home-within')));
    await tester.pumpAndSettle();
    expect(find.text('7 days within your daily amount'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-within')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('within-milestone')), findsNothing);
  });

  testAppWidgets('no card before a day has a kept amount', (tester) async {
    final db = openTestDatabase();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          withinDailyAmountProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: WithinDailyAmountCard()),
        ),
      ),
    );
    await settleFrames(tester);
    expect(find.byKey(const Key('home-within')), findsNothing);
  });

  testAppWidgets('the weekly check-in shows three lines', (tester) async {
    final db = openTestDatabase();
    await _pumpCards(tester, db: db, days: _week(_sunday), week: _week3);
    expect(find.text('Your week in three lines'), findsOneWidget);
    expect(find.text('Weekly check-in · ready'), findsOneWidget);
    await tester.tap(find.byKey(const Key('home-check-in')));
    await tester.pumpAndSettle();
    expect(find.text('Mon 16 to Sun 22 Nov'), findsOneWidget);
    expect(
      find.text(
        'You spent 4,100 less than last week, most of it on eating out.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Three no-spend days, the most this month.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Transport is 1,900 above its usual week. Try keeping it to 1,500.',
      ),
      findsOneWidget,
    );
    expect(find.text('See Insights'), findsOneWidget);
  });

  testAppWidgets('turned off in Profile, the cards hide', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(
      () => DriftAppSettingsRepository(db).writeJson(
        HabitSettingsController.settingsKey,
        const HabitSettings(
          noSpendOnHome: false,
          sundayCheckIn: false,
        ).toJson(),
      ),
    );
    await _pumpCards(tester, db: db, days: _week(_sunday), week: _week3);
    expect(find.byKey(const Key('home-within')), findsNothing);
    expect(find.byKey(const Key('home-check-in')), findsNothing);
  });

  testAppWidgets('Profile › Habits turns each off and sets the notification', (
    tester,
  ) async {
    final db = openTestDatabase();
    final notifications = FakeReminderNotifications();
    await pumpApp(tester, db: db, notifications: notifications);
    await finishOnboarding(tester);
    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();

    await tapText(tester, 'Reminders');
    await settleFrames(tester);
    expect(
      notifications.scheduled.where(
        (r) => r.kind == ReminderKind.weeklyCheckIn,
      ),
      hasLength(1),
    );

    await scrollTo(tester, find.text('HABITS'));
    expect(find.text('Days within your daily amount on Home'), findsOneWidget);
    expect(find.text('Sunday at 18:00'), findsOneWidget);
    await tapText(tester, 'Weekly check-in');
    await settleFrames(tester);
    expect(find.text('Notify me'), findsNothing);
    expect(
      notifications.scheduled.where(
        (r) => r.kind == ReminderKind.weeklyCheckIn,
      ),
      isEmpty,
    );
    final saved = await tester.runAsync(
      () =>
          DriftAppSettingsRepository(db)
              .readJson(HabitSettingsController.settingsKey),
    );
    expect(saved, containsPair('sundayCheckIn', false));
    expect(saved, containsPair('noSpendOnHome', true));
  });
}

/// A [Semantics] widget saying [label], whether or not it is on screen.
Finder _said(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);
