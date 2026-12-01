import '../../core/money/money.dart';
import '../books/journal_balances.dart';
import '../ledger/fuliza.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';
import 'spending_charts.dart';

/// One payment (or money in) among a month's biggest.
typedef BigPayment = ({
  String name,
  CalendarDate date,
  int amountMinor,
  int? categoryId,
});

/// A month looked back on: what was spent and came in, against the month
/// before, the average a day, the no-spend days, the top categories and
/// the biggest payments. With [moneyIn], categories and payments are of
/// money in.
class MonthLookBack {
  const MonthLookBack({
    required this.month,
    required this.spentMinor,
    required this.inMinor,
    required this.previousSpentMinor,
    required this.previousInMinor,
    required this.days,
    required this.noSpendDays,
    required this.top,
    required this.biggest,
    this.moneyIn = false,
  });

  /// Works out [month] from [history], which should reach back to the
  /// month before it and one more, so Fuliza repayments find their draws.
  /// Only days up to [today] count towards the average and no-spend days.
  factory MonthLookBack.of(
    Iterable<LedgerEntry> history, {
    required YearMonth month,
    required CalendarDate today,
    bool moneyIn = false,
    String? currency,
    JournalBalances? journal,
    int topCount = 3,
  }) {
    currency ??= BaseCurrency.code;
    final all = history.where((e) => e.currency == currency).toList();
    final fuliza = FulizaLedger.of(all);
    final before = month.previous;
    var spent = 0, income = 0, spentBefore = 0, incomeBefore = 0;
    final byDay = <CalendarDate, int>{};
    final byKey = <SliceKey, int>{};
    final payments = <BigPayment>[];
    for (final e in all) {
      final date = e.date;
      final inMonth = month.contains(date);
      if (!inMonth && !before.contains(date)) continue;
      final out = spendingPartsOf(e, fuliza, journal: journal);
      final outMinor = out.fold(0, (sum, p) => sum + p.$2);
      final inMinor = incomeOf(e);
      if (!inMonth) {
        spentBefore += outMinor;
        incomeBefore += inMinor;
        continue;
      }
      spent += outMinor;
      income += inMinor;
      byDay[date] = (byDay[date] ?? 0) + outMinor;
      for (final (key, amount) in moneyIn ? incomePartsOf(e) : out) {
        if (key is FeesSlice) continue;
        byKey[key] = (byKey[key] ?? 0) + amount;
      }
      final one = moneyIn ? inMinor : spendingOf(e);
      if (one > 0) {
        payments.add((
          name: e.payeeName ?? e.counterpartyName ?? 'Payment',
          date: date,
          amountMinor: one,
          categoryId: e.categoryId,
        ));
      }
    }
    final last = month.lastDay.isBefore(today)
        ? month.lastDay
        : today.addDays(-1);
    final days = last.isBefore(month.firstDay) ? 0 : last.day;
    var noSpend = 0;
    for (var d = 1; d <= days; d++) {
      if ((byDay[CalendarDate(month.year, month.month, d)] ?? 0) <= 0) {
        noSpend++;
      }
    }
    final top = [
      for (final MapEntry(:key, :value) in byKey.entries)
        if (value > 0) (key: key, amountMinor: value),
    ]..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));
    payments.sort((a, b) => b.amountMinor.compareTo(a.amountMinor));
    return MonthLookBack(
      month: month,
      spentMinor: spent,
      inMinor: income,
      previousSpentMinor: spentBefore,
      previousInMinor: incomeBefore,
      days: days,
      noSpendDays: noSpend,
      top: top.take(topCount).toList(),
      biggest: payments.take(topCount).toList(),
      moneyIn: moneyIn,
    );
  }

  final YearMonth month;
  final int spentMinor;
  final int inMinor;
  final int previousSpentMinor;
  final int previousInMinor;

  /// Days of [month] over, up to yesterday.
  final int days;
  final int noSpendDays;

  /// The biggest categories, largest first.
  final List<Slice> top;

  /// The biggest payments (or money in), largest first.
  final List<BigPayment> biggest;
  final bool moneyIn;

  /// Spent (or money in) less the month before's.
  int get changeMinor =>
      moneyIn ? inMinor - previousInMinor : spentMinor - previousSpentMinor;

  /// What was spent on an average day so far, in whole shillings; null
  /// before a day is over.
  int? get averageADayMinor =>
      days == 0 ? null : spentMinor ~/ days ~/ 100 * 100;

  /// Money in less spent.
  int get keptMinor => inMinor - spentMinor;
}
