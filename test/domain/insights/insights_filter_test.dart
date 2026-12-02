import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/insights/insights_filter.dart';
import 'package:pesaclarity/src/domain/insights/spending_charts.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_role.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

void main() {
  // Tuesday 1 December 2026.
  final today = CalendarDate(2026, 12, 1);

  group('time', () {
    ChartWindow w(InsightsTime t) => t.window(today);

    test('each preset and its time before', () {
      const lastMonth = InsightsTime.preset(InsightsTimeKind.lastMonth);
      expect(w(lastMonth).start, CalendarDate(2026, 11, 1));
      expect(w(lastMonth).end, CalendarDate(2026, 12, 1));
      expect(lastMonth.previous(w(lastMonth)).start, CalendarDate(2026, 10, 1));

      const three = InsightsTime.preset(InsightsTimeKind.last3Months);
      expect(w(three).start, CalendarDate(2026, 9, 1));
      expect(three.previous(w(three)).start, CalendarDate(2026, 6, 1));

      const year = InsightsTime.preset(InsightsTimeKind.thisYear);
      expect(year.previous(w(year)).start, CalendarDate(2025, 1, 1));

      const week = InsightsTime.preset(InsightsTimeKind.thisWeek);
      expect(w(week).start, CalendarDate(2026, 11, 30));
      expect(week.previous(w(week)).start, CalendarDate(2026, 11, 23));
    });

    test('a custom range takes both days and as many days before', () {
      final custom = InsightsTime.custom(
        CalendarDate(2026, 11, 10),
        CalendarDate(2026, 11, 24),
      );
      expect(w(custom).days, 15);
      expect(custom.previous(w(custom)).start, CalendarDate(2026, 10, 26));
      expect(custom.shownMonth(today), isNull);
    });

    test('a month is a shown month the arrows can step', () {
      final nov = InsightsTime.month(YearMonth(2026, 11));
      expect(nov.shownMonth(today), YearMonth(2026, 11));
    });
  });

  group('accounts', () {
    final at = eat(2026, 11, 20);
    // A move from account 1 to account 2, and one from 1 to 3.
    final out12 = entry(id: 10, at: at, amount: 50000, transferPairId: 11);
    final in12 = entry(
      id: 11,
      at: at,
      amount: 50000,
      accountId: 2,
      direction: TransactionDirection.inflow,
      transferPairId: 10,
    );
    final out13 = entry(id: 12, at: at, amount: 20000, transferPairId: 13);
    final in13 = entry(
      id: 13,
      at: at,
      amount: 20000,
      accountId: 3,
      direction: TransactionDirection.inflow,
      transferPairId: 12,
    );
    final shop = entry(id: 14, at: at, amount: 1000, accountId: 3);
    final all = [out12, in12, out13, in13, shop];

    test('all accounts leaves every entry as it is', () {
      expect(const InsightsFilter().onPicked(all), all);
    });

    test('a move between picked accounts stays a move; one to an account '
        'not picked is money out', () {
      final picked = const InsightsFilter(accountIds: {1, 2}).onPicked(all);
      expect(picked.map((e) => e.id), [10, 11, 12]);
      expect(roleOf(picked[0]), LedgerRole.ownTransfer);
      expect(roleOf(picked[1]), LedgerRole.ownTransfer);
      expect(roleOf(picked[2]), LedgerRole.spending);
    });

    test('a move in from an account not picked is money in', () {
      final picked = const InsightsFilter(accountIds: {3}).onPicked(all);
      expect(picked.map((e) => e.id), [13, 14]);
      expect(roleOf(picked[0]), LedgerRole.income);
    });
  });

  test('money in charts income by category', () {
    final chart = SpendingChart.forWindow(
      [
        entry(
          at: eat(2026, 11, 3),
          amount: 4500000,
          direction: TransactionDirection.inflow,
          kind: TransactionKind.bank,
          categoryId: 7,
          categoryType: CategoryType.income,
        ),
        entry(at: eat(2026, 11, 4), amount: 120000, categoryId: 8),
      ],
      window: ChartWindow(CalendarDate(2026, 11, 1), CalendarDate(2026, 12, 1)),
      previous: ChartWindow(
        CalendarDate(2026, 10, 1),
        CalendarDate(2026, 11, 1),
      ),
      today: today,
      moneyIn: true,
    );
    expect(chart.totalMinor, 4500000);
    expect(chart.slices.single.key, const CategorySlice(7));
  });
}
