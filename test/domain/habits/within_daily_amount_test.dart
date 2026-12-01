import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/habits/within_daily_amount.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

CalendarDate _nov(int day) => CalendarDate(2026, 11, day);

void main() {
  // Thursday 26 November 2026.
  final today = _nov(26);
  final amounts = {for (var d = 10; d <= 30; d++) _nov(d): 100000};

  test('a day at its amount is within; over it, it is not', () {
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: {_nov(20): 100000, _nov(21): 100001},
      amounts: amounts,
    );
    final byDate = {for (final d in within.days) d.date: d};
    expect(byDate[_nov(20)]!.verdict, DayVerdict.within);
    expect(byDate[_nov(21)]!.verdict, DayVerdict.over);
    // Before amounts were kept, nothing is estimated.
    expect(byDate[_nov(9)]!.verdict, DayVerdict.none);
    expect(within.judgedIn(today.yearMonth), 16);
    expect(within.withinIn(today.yearMonth), 15);
    // Seven days within earned a freeze, which kept the run through the
    // 21st.
    expect(byDate[_nov(21)]!.frozen, isTrue);
    expect(within.runNow, 15);
    expect(within.longestIn(today.yearMonth), 15);
  });

  test('today is never judged until it ends', () {
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: {today: 900000},
      amounts: amounts,
    );
    final day = within.days.firstWhere((d) => d.date == today);
    expect(day.verdict, DayVerdict.none);
    expect(within.runNow, 16);
  });

  test('a day with no kept amount neither adds to a run nor ends it', () {
    final gap = {...amounts}..remove(_nov(23));
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: const {},
      amounts: gap,
    );
    expect(within.runNow, 15);
  });

  test('says when a run ended, and the month before on the 1st', () {
    // Five days within earn no freeze, so the 25th ends the run.
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: {_nov(25): 150000},
      amounts: {for (var d = 20; d <= 30; d++) _nov(d): 100000},
    );
    expect(within.runNow, 0);
    expect(within.endedRun, (length: 5, on: _nov(25)));

    final first = WithinDailyAmount.of(
      today: CalendarDate(2026, 12, 1),
      from: _nov(1),
      spent: const {},
      amounts: amounts,
    );
    expect(first.shownMonth, YearMonth(2026, 11));
    expect(first.withinIn(first.shownMonth), 21);
  });

  test('milestones come once each, the highest reached', () {
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: const {},
      amounts: amounts,
    );
    expect(within.milestoneToShow({}), 7);
    expect(within.milestoneToShow({7}), isNull);
  });

  test('the week runs Monday to Sunday', () {
    final within = WithinDailyAmount.of(
      today: today,
      from: _nov(1),
      spent: const {},
      amounts: amounts,
    );
    final week = within.weekOf(today);
    expect(week.first.date, _nov(23));
    expect(week.last.date, _nov(29));
  });

  group('freezes', () {
    final days = {for (var d = 1; d <= 30; d++) _nov(d): 100000};

    test('one is earned per 7 days within and used on a day over', () {
      final within = WithinDailyAmount.of(
        today: today,
        from: _nov(1),
        spent: {_nov(20): 150000},
        amounts: days,
      );
      final over = within.days.firstWhere((d) => d.date == _nov(20));
      expect(over.isOver, isTrue);
      expect(over.frozen, isTrue);
      // The run survives; the day still counts as over.
      expect(within.runNow, 24);
      expect(within.withinIn(today.yearMonth), 24);
      expect(within.endedRun, isNull);
      // Two earned by the 14th, one used on the 20th, one earned on the 22nd.
      expect(within.freezesHeld, 2);
      expect(within.latestFreeze, (on: _nov(20), run: 19));
    });

    test('at most two are held, and without one a day over ends the run', () {
      final long = WithinDailyAmount.of(
        today: today,
        from: _nov(1),
        spent: const {},
        amounts: days,
      );
      expect(long.freezesHeld, 2);
      final early = WithinDailyAmount.of(
        today: today,
        from: _nov(1),
        spent: {_nov(3): 150000},
        amounts: days,
      );
      expect(early.days.firstWhere((d) => d.date == _nov(3)).frozen, isFalse);
      expect(early.runNow, 22);
    });
  });
}
