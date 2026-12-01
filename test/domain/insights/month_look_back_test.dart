import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/insights/month_look_back.dart';
import 'package:pesaclarity/src/domain/insights/spending_charts.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

void main() {
  final nov = YearMonth(2026, 11);
  final history = [
    entry(at: eat(2026, 10, 5), amount: 300000, categoryId: 1),
    entry(at: eat(2026, 11, 2), amount: 120000, categoryId: 1),
    entry(at: eat(2026, 11, 3), amount: 624000, categoryId: 1),
    entry(at: eat(2026, 11, 3), amount: 50000, categoryId: 2),
    entry(
      at: eat(2026, 11, 25),
      amount: 4500000,
      direction: TransactionDirection.inflow,
      kind: TransactionKind.bank,
      categoryId: 3,
      categoryType: CategoryType.income,
    ),
  ];

  test('a past month: spent, money in, the change, average and no-spend', () {
    final back = MonthLookBack.of(
      history,
      month: nov,
      today: CalendarDate(2026, 12, 1),
    );
    expect(back.spentMinor, 794000);
    expect(back.inMinor, 4500000);
    expect(back.changeMinor, 494000);
    expect(back.days, 30);
    expect(back.averageADayMinor, 26400);
    expect(back.noSpendDays, 28);
    expect(back.top.first.key, const CategorySlice(1));
    expect(back.biggest.first.amountMinor, 624000);
    expect(back.keptMinor, 4500000 - 794000);
  });

  test('this month counts only the days over', () {
    final back = MonthLookBack.of(
      history,
      month: nov,
      today: CalendarDate(2026, 11, 4),
    );
    expect(back.days, 3);
    expect(back.noSpendDays, 1);
  });

  test('money in ranks money in', () {
    final back = MonthLookBack.of(
      history,
      month: nov,
      today: CalendarDate(2026, 12, 1),
      moneyIn: true,
    );
    expect(back.top.single.key, const CategorySlice(3));
    expect(back.biggest.single.amountMinor, 4500000);
    expect(back.changeMinor, 4500000);
  });
}
