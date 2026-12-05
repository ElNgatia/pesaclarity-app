import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/budget/my_plan.dart';
import 'package:pesaclarity/src/domain/budget/until_next_money.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/forecast/cash_flow_forecast.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

final today = CalendarDate(2026, 12, 2);

UntilNextMoney _plan({
  CalendarDate? lastDay,
  int paceMinor = 40000,
  int protectedDailyMinor = 0,
  NextMoneyBasis basis = NextMoneyBasis.rhythm,
}) => UntilNextMoney.calculate(
  today: today,
  basis: basis,
  onHandAtStartMinor: kes(50000),
  billsMinor: kes(5000),
  spentTodayMinor: 0,
  paceMinor: paceMinor,
  usualTodayMinor: kes(5000),
  historyDays: 60,
  nextMoney: CalendarDate(2026, 12, 25),
  lastDay: lastDay,
  protectedDailyMinor: protectedDailyMinor,
);

void main() {
  group('settings', () {
    test('the defaults leave the plan as it was', () {
      const settings = MyPlanSettings();
      expect(settings.lastDayOn(today), isNull);
      const learnt = SpendingPace(weekdayMinor: 300, weekendMinor: 500);
      expect(identical(settings.paceFrom(learnt), learnt), isTrue);
      expect(settings.ownPace, isNull);
      expect(MyPlanSettings.fromJson(null).toJson(), settings.toJson());

      final before = UntilNextMoney.calculate(
        today: today,
        basis: NextMoneyBasis.rhythm,
        onHandAtStartMinor: kes(50000),
        billsMinor: kes(5000),
        spentTodayMinor: 0,
        paceMinor: 40000,
        usualTodayMinor: kes(5000),
        historyDays: 60,
        nextMoney: CalendarDate(2026, 12, 25),
      );
      final after = _plan(
        lastDay: settings.lastDayOn(today),
        protectedDailyMinor: protectedDailyMinor(const {}, const {}),
      );
      expect(after.days, before.days);
      expect(after.dailyMinor, before.dailyMinor);
      expect(after.lastsUntil, before.lastsUntil);
      expect(after.spareMinor, before.spareMinor);
      expect(after.protectedMinor, 0);
      expect(after.pickedLastDay, isFalse);
    });

    test('round-trips through JSON', () {
      final settings = MyPlanSettings(
        end: PlanEnd.pickedDate,
        endDate: CalendarDate(2026, 12, 20),
        pace: PaceSource.own,
        ownPaceMinor: kes(2000),
        protectedCategoryIds: const {4, 2},
      );
      final back = MyPlanSettings.fromJson(settings.toJson());
      expect(back.toJson(), settings.toJson());
      expect(back.endDate, CalendarDate(2026, 12, 20));
      expect(back.protectedCategoryIds, {2, 4});
    });

    test('a picked day already past falls back to the default', () {
      final settings = MyPlanSettings(
        end: PlanEnd.pickedDate,
        endDate: CalendarDate(2026, 12, 1),
      );
      expect(settings.lastDayOn(today), isNull);
      expect(settings.lastDayOn(CalendarDate(2026, 11, 30)), isNotNull);
      expect(
        MyPlanSettings(
          end: PlanEnd.pickedDate,
          endDate: today,
        ).lastDayOn(today),
        today,
      );
    });

    test('an own pace is the same every day', () {
      final settings = MyPlanSettings(
        pace: PaceSource.own,
        ownPaceMinor: kes(2000),
      );
      final pace = settings.paceFrom(
        const SpendingPace(weekdayMinor: 1, weekendMinor: 2),
      );
      expect(pace.weekdayMinor, kes(2000));
      expect(pace.weekendMinor, kes(2000));
      expect(dailyPaceMinor(pace), kes(2000));
      // Chosen but never set: the learnt pace stays.
      expect(const MyPlanSettings(pace: PaceSource.own).ownPace, isNull);
    });
  });

  group('the plan', () {
    test('a picked day ends the plan there', () {
      final r = _plan(lastDay: CalendarDate(2026, 12, 11));
      // 2 to 11 December, both days in.
      expect(r.days, 10);
      expect(r.lastDay, CalendarDate(2026, 12, 11));
      expect(r.pickedLastDay, isTrue);
      // 50,000 less 5,000 buffer and 5,000 bills, over 10 days; a usual
      // day of 5,000 caps it.
      expect(r.dailyMinor, kes(4000));
    });

    test('a protected amount comes off before the daily amount', () {
      final plain = _plan();
      final r = _plan(protectedDailyMinor: kes(500));
      expect(r.days, plain.days);
      expect(r.protectedMinor, kes(500) * r.days);
      // 40,000 usable less 500 a day for 23 days, over 23 days.
      expect(r.dailyMinor, (kes(40000) - kes(500) * 23) ~/ 23);
      expect(r.dailyMinor, lessThan(plain.dailyMinor));
    });

    test('an own pace changes when the money runs out', () {
      final r = _plan(paceMinor: kes(5000));
      // (50,000 - 5,000) / 5,000 lasts 9 days.
      expect(r.lastsUntil, today.addDays(9));
      expect(r.runsOutEarly, isTrue);
    });
  });

  group('protected spend', () {
    test('is the usual daily spend over eight weeks', () {
      final entries = [
        // 5,600 of food in the window: 100 a day over 56 days.
        for (var i = 1; i <= 7; i++)
          entry(
            at: today
                .addDays(-i * 7)
                .startInstant
                .add(const Duration(hours: 12)),
            amount: kes(800),
            categoryId: 1,
            categoryType: CategoryType.expense,
          ),
        // Before the window: left out.
        entry(
          at: today.addDays(-60).startInstant,
          amount: kes(9000),
          categoryId: 1,
          categoryType: CategoryType.expense,
        ),
        // Another category, not asked for.
        entry(
          at: today.addDays(-3).startInstant,
          amount: kes(9000),
          categoryId: 2,
          categoryType: CategoryType.expense,
        ),
      ];
      final usual = usualDailySpend(entries, today: today, categoryIds: {1, 3});
      expect(usual, {1: kes(100), 3: 0});
      expect(protectedDailyMinor(usual, {1}), kes(100));
      expect(protectedDailyMinor(usual, {1, 3, 9}), kes(100));
    });

    test('a short history averages over the days it has', () {
      final usual = usualDailySpend(
        [
          entry(
            at: today.addDays(-2).startInstant,
            amount: kes(1000),
            categoryId: 1,
            categoryType: CategoryType.expense,
          ),
        ],
        today: today,
        categoryIds: {1},
        historyFrom: today.addDays(-10),
      );
      expect(usual[1], kes(100));
    });
  });
}
