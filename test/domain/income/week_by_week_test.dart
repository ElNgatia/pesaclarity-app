import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/income/week_by_week.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

void main() {
  // Wednesday; the week started on Monday 2 November.
  final today = CalendarDate(2026, 11, 4);

  /// Eight usual weeks: 4,000 in on Tuesday, 3,000 out on Wednesday.
  List<LedgerEntry> usualWeeks() => [
    for (var w = 1; w <= usualWeeksCount; w++) ...[
      inflow(
        at: eat(2026, 11, 3 - 7 * w, 10),
        amount: kes(4000),
        payeeId: 1,
        categoryType: CategoryType.income,
      ),
      entry(
        at: eat(2026, 11, 4 - 7 * w, 10),
        amount: kes(3000),
        categoryType: CategoryType.expense,
      ),
    ],
  ];

  List<LedgerEntry> thisWeek({required int inKes, required int outKes}) => [
    inflow(
      at: eat(2026, 11, 2, 9),
      amount: kes(inKes),
      payeeId: 1,
      categoryType: CategoryType.income,
    ),
    entry(
      at: eat(2026, 11, 3, 9),
      amount: kes(outKes),
      categoryType: CategoryType.expense,
    ),
  ];

  test('weeks start on Monday', () {
    expect(weekStartOf(today), CalendarDate(2026, 11, 2));
    expect(weekStartOf(CalendarDate(2026, 11, 8)), CalendarDate(2026, 11, 2));
    expect(weekStartOf(CalendarDate(2026, 11, 9)), CalendarDate(2026, 11, 9));
  });

  test('a usual week comes from the weeks before this one', () {
    final plan = WeekByWeek.of([
      ...usualWeeks(),
      ...thisWeek(inKes: 7000, outKes: 1000),
    ], today: today);
    expect(plan.usualInMinor, kes(4000));
    expect(plan.usualOutMinor, kes(3000));
    expect(plan.thisWeek.inMinor, kes(7000));
    expect(plan.thisWeek.outMinor, kes(1000));
    expect(plan.shown, hasLength(weeksShown));
    expect(plan.targetMinor, kes(3000));
  });

  /// The same KES 10,000 in on Monday and KES 8,000 out on Tuesday, this
  /// week and in each of the [weeks] before it.
  List<LedgerEntry> sameEachWeek(int weeks) => [
    for (var w = 0; w <= weeks; w++) ...[
      inflow(
        at: eat(2026, 11, 2 - 7 * w, 9),
        amount: kes(10000),
        payeeId: 1,
        categoryType: CategoryType.income,
      ),
      entry(
        at: eat(2026, 11, 3 - 7 * w, 9),
        amount: kes(8000),
        categoryType: CategoryType.expense,
      ),
    ],
  ];

  test('a usual week counts only the weeks since the records began', () {
    // Four weeks of records, each like this one: an ordinary week.
    final plan = WeekByWeek.of(sameEachWeek(4), today: today);
    expect(plan.usualWeeks, 4);
    expect(plan.knowsUsualWeek, isTrue);
    // Not halved by the four weeks before the first record.
    expect(plan.usualInMinor, kes(10000));
    expect(plan.usualOutMinor, kes(8000));
    expect(plan.targetMinor, kes(8000));
    expect(plan.extraMinor, 0);
    expect(plan.suggestAddMinor, 0);
    expect(plan.suggestTakeMinor, 0);
  });

  test('the week the records began in counts only when it is whole', () {
    // The first record is on Tuesday 6 October: that week is left out.
    final plan = WeekByWeek.of([
      ...sameEachWeek(3),
      entry(
        at: eat(2026, 10, 6, 9),
        amount: kes(500),
        categoryType: CategoryType.expense,
      ),
    ], today: today);
    expect(plan.usualWeeks, 3);
    expect(plan.usualOutMinor, kes(8000));
  });

  test('with too few weeks of records there is no usual week yet', () {
    final pot = RainyDayFund([
      RainyDayMove(on: CalendarDate(2026, 10, 27), amountMinor: kes(5000)),
    ]);
    for (final history in [
      // Two weeks of records, then a week with far more in.
      [...sameEachWeek(2), ...thisWeek(inKes: 30000, outKes: 1000)],
      // And a week with nothing in.
      [
        for (final e in sameEachWeek(2))
          if (e.isOutflow || e.date.isBefore(CalendarDate(2026, 11, 2))) e,
      ],
      <LedgerEntry>[],
    ]) {
      final plan = WeekByWeek.of(history, today: today, fund: pot);
      expect(plan.knowsUsualWeek, isFalse);
      expect(plan.usualInMinor, 0);
      expect(plan.usualOutMinor, 0);
      expect(plan.targetMinor, 0);
      // Neither a good week nor a lean one.
      expect(plan.extraMinor, 0);
      expect(plan.suggestAddMinor, 0);
      expect(plan.suggestTakeMinor, 0);
    }
  });

  test('a good week suggests half the extra, once, up to the target', () {
    final history = [...usualWeeks(), ...thisWeek(inKes: 7000, outKes: 1000)];
    final plan = WeekByWeek.of(history, today: today);
    expect(plan.extraMinor, kes(3000));
    expect(plan.suggestAddMinor, kes(1500));
    expect(plan.suggestTakeMinor, 0);

    final added = RainyDayFund([
      RainyDayMove(on: today, amountMinor: kes(1500)),
    ]);
    expect(
      WeekByWeek.of(history, today: today, fund: added).suggestAddMinor,
      0,
    );

    final nearlyFull = RainyDayFund([
      RainyDayMove(on: CalendarDate(2026, 10, 20), amountMinor: kes(2550)),
    ]);
    // Room for 450, rounded down to whole hundreds.
    expect(
      WeekByWeek.of(history, today: today, fund: nearlyFull).suggestAddMinor,
      kes(400),
    );
  });

  test(
    'a lean week can take what it falls short, up to the rainy day fund',
    () {
      final history = [...usualWeeks(), ...thisWeek(inKes: 1000, outKes: 2500)];
      final pot = RainyDayFund([
        RainyDayMove(on: CalendarDate(2026, 10, 20), amountMinor: kes(5000)),
      ]);
      final plan = WeekByWeek.of(history, today: today, fund: pot);
      expect(plan.suggestAddMinor, 0);
      expect(plan.suggestTakeMinor, kes(2000));

      final small = RainyDayFund([
        RainyDayMove(on: CalendarDate(2026, 10, 20), amountMinor: kes(800)),
      ]);
      expect(
        WeekByWeek.of(history, today: today, fund: small).suggestTakeMinor,
        kes(800),
      );
    },
  );

  test('the rainy day fund keeps its moves and never goes below zero', () {
    final pot = const RainyDayFund()
        .withMove(RainyDayMove(on: today, amountMinor: kes(1000)))
        .withMove(RainyDayMove(on: today, amountMinor: -kes(1500)));
    expect(pot.balanceMinor, 0);
    final back = RainyDayFund.fromJson(pot.toJson());
    expect(back.moves, hasLength(2));
    expect(back.moves.last.amountMinor, -kes(1500));
    expect(RainyDayFund.fromJson(null).balanceMinor, 0);
  });
}
