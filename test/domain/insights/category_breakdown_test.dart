import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/insights/category_breakdown.dart';
import 'package:pesaclarity/src/domain/insights/spending_charts.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

var _id = 1;

const _transport = 2;
const _fuel = 10;
const _uber = 11;

LedgerEntry _out(DateTime at, int shillings, {int? sub, int category = 2}) =>
    LedgerEntry(
      id: _id++,
      accountId: 1,
      occurredAt: at,
      amountMinor: kes(shillings),
      direction: TransactionDirection.outflow,
      kind: TransactionKind.till,
      categoryId: category,
      subcategoryId: sub,
      categoryType: CategoryType.expense,
    );

void main() {
  final today = CalendarDate(2026, 11, 20);
  final window = ChartWindow.of(ChartPeriod.month, today);
  final entries = [
    _out(eat(2026, 11, 2), 6000, sub: _fuel),
    _out(eat(2026, 11, 9), 3800, sub: _fuel),
    _out(eat(2026, 11, 3), 450, sub: _uber),
    _out(eat(2026, 11, 4), 1310),
    // Another category, and last month.
    _out(eat(2026, 11, 5), 999, category: 1),
    _out(eat(2026, 10, 5), 12000, sub: _fuel),
  ];

  test('splits a category by subcategory, its own spending last', () {
    final b = CategoryBreakdown.of(
      entries,
      categoryId: _transport,
      window: window,
      previous: window.previous(ChartPeriod.month),
    );
    expect(b.rows.map((r) => (r.subcategoryId, r.amountMinor, r.count)), [
      (_fuel, kes(9800), 2),
      (_uber, kes(450), 1),
      (null, kes(1310), 1),
    ]);
    expect(b.totalMinor, kes(11560));
    expect(b.count, 4);
    expect(b.previousMinor, kes(12000));
    expect(b.changeMinor, kes(-440));
    expect(b.percentOf(b.rows.first), 85);
  });

  test('a refund in the category has no share, and the rest share 100', () {
    // Uber KES 1,000, and KES 400 refunded under Transport itself.
    final b = CategoryBreakdown.of(
      [
        _out(eat(2026, 11, 3), 1000, sub: _uber),
        inflow(
          at: eat(2026, 11, 4),
          amount: kes(400),
          payeeId: 4,
          categoryId: _transport,
          categoryType: CategoryType.expense,
        ),
      ],
      categoryId: _transport,
      window: window,
      previous: window.previous(ChartPeriod.month),
    );
    expect(b.rows.map((r) => (r.subcategoryId, r.amountMinor)), [
      (_uber, kes(1000)),
      (null, kes(-400)),
    ]);
    // The total is still net of the refund, as the ring's slice is.
    expect(b.totalMinor, kes(600));
    // Not 167% and -67%.
    expect([for (final r in b.rows) b.percentOf(r)], [100, 0]);
    expect([for (final r in b.rows) b.shareOf(r)], [1, 0]);
  });

  test('whole-number shares add up to 100', () {
    CategoryBreakdown of(List<int> shillings) => CategoryBreakdown.of(
      [
        for (final (i, amount) in shillings.indexed)
          _out(eat(2026, 11, 3), amount, sub: 11 + i),
      ],
      categoryId: _transport,
      window: window,
      previous: window.previous(ChartPeriod.month),
    );
    List<int> shares(CategoryBreakdown b) => [
      for (final r in b.rows) b.percentOf(r),
    ];

    // Three equal parts: not 33, 33 and 33.
    expect(shares(of([1000, 1000, 1000])), [34, 33, 33]);
    // 0.5% each would round up to 1 twice, and make 101.
    expect(shares(of([9900, 50, 50])), [99, 1, 0]);
    expect(shares(of([4000, 2000, 1000])), [57, 29, 14]);
    expect(shares(of([700])), [100]);
  });

  test('the ring keeps the category as one slice with the same total', () {
    final chart = SpendingChart.of(
      entries,
      period: ChartPeriod.month,
      today: today,
    );
    final slice = chart.slices.firstWhere(
      (s) => s.key == const CategorySlice(_transport),
    );
    expect(slice.amountMinor, kes(11560));
    expect(
      chart.slices.any((s) => s.key == const CategorySlice(_fuel)),
      isFalse,
    );
  });
}
