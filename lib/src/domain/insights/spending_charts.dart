import '../../core/money/money.dart';
import '../books/journal_balances.dart';
import '../ledger/fuliza.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';
import '../time/week_start.dart';

/// The stretch of time a chart covers.
enum ChartPeriod { week, month, year }

/// Days `[start, end)`.
class ChartWindow {
  const ChartWindow(this.start, this.end);

  /// The [period] holding [today]; weeks start on [weekStartsOn] (see
  /// [FirstWeekday]).
  factory ChartWindow.of(
    ChartPeriod period,
    CalendarDate today, {
    int? weekStartsOn,
  }) => switch (period) {
    ChartPeriod.week => ChartWindow(
      weekStartOn(today, weekStartsOn),
      weekStartOn(today, weekStartsOn).addDays(7),
    ),
    ChartPeriod.month => ChartWindow(
      today.yearMonth.firstDay,
      today.yearMonth.next.firstDay,
    ),
    ChartPeriod.year => ChartWindow(
      CalendarDate(today.year, 1, 1),
      CalendarDate(today.year + 1, 1, 1),
    ),
  };

  final CalendarDate start;
  final CalendarDate end;

  int get days => start.daysUntil(end);

  /// The window of the same [period] just before this one.
  ChartWindow previous(ChartPeriod period) => switch (period) {
    ChartPeriod.week => ChartWindow(start.addDays(-7), start),
    ChartPeriod.month => ChartWindow(start.yearMonth.previous.firstDay, start),
    ChartPeriod.year => ChartWindow(CalendarDate(start.year - 1, 1, 1), start),
  };

  bool contains(CalendarDate date) =>
      !date.isBefore(start) && date.isBefore(end);
}

/// What one slice of the spending chart stands for.
sealed class SliceKey {
  const SliceKey();
}

final class CategorySlice extends SliceKey {
  const CategorySlice(this.categoryId);

  final int categoryId;

  @override
  bool operator ==(Object other) =>
      other is CategorySlice && other.categoryId == categoryId;

  @override
  int get hashCode => categoryId.hashCode;
}

/// Transaction costs and charges.
final class FeesSlice extends SliceKey {
  const FeesSlice();
}

/// Spending with no category yet.
final class UncategorisedSlice extends SliceKey {
  const UncategorisedSlice();
}

/// The smaller slices, put together.
final class OtherSlice extends SliceKey {
  const OtherSlice();
}

typedef Slice = ({SliceKey key, int amountMinor});

/// Spending in a window by category, and day by day against the window
/// before it.
class SpendingChart {
  const SpendingChart({
    required this.window,
    required this.slices,
    required this.totalMinor,
    required this.cumulative,
    required this.previousCumulative,
  });

  /// Charts [period] around [today] from [history], which should reach back
  /// to the start of the previous window and a month before it, so Fuliza
  /// repayments find their draws. At most [maxSlices] slices; the rest are
  /// put together as [OtherSlice].
  factory SpendingChart.of(
    Iterable<LedgerEntry> history, {
    required ChartPeriod period,
    required CalendarDate today,
    String? currency,
    int maxSlices = 6,
    JournalBalances? journal,
  }) {
    final window = ChartWindow.of(period, today);
    return SpendingChart.forWindow(
      history,
      window: window,
      previous: window.previous(period),
      today: today,
      currency: currency,
      maxSlices: maxSlices,
      journal: journal,
    );
  }

  /// Charts [window] against [previous] from [history], which should reach
  /// back to the start of [previous] and a month before it. With
  /// [moneyIn], income by category in place of spending.
  factory SpendingChart.forWindow(
    Iterable<LedgerEntry> history, {
    required ChartWindow window,
    required ChartWindow previous,
    required CalendarDate today,
    bool moneyIn = false,
    String? currency,
    int maxSlices = 6,
    JournalBalances? journal,
  }) {
    currency ??= BaseCurrency.code;
    final all = history.where((e) => e.currency == currency).toList();
    final fuliza = FulizaLedger.of(all);
    final before = previous;

    final byKey = <SliceKey, int>{};
    final daily = List.filled(window.days, 0);
    final previousDaily = List.filled(before.days, 0);
    for (final entry in all) {
      final date = entry.date;
      final inWindow = window.contains(date);
      if (!inWindow && !before.contains(date)) continue;
      final parts = moneyIn
          ? incomePartsOf(entry)
          : spendingPartsOf(entry, fuliza, journal: journal);
      if (parts.isEmpty) continue;
      if (inWindow) {
        final day = window.start.daysUntil(date);
        for (final (key, amount) in parts) {
          byKey[key] = (byKey[key] ?? 0) + amount;
          daily[day] += amount;
        }
      } else {
        final day = before.start.daysUntil(date);
        for (final (_, amount) in parts) {
          previousDaily[day] += amount;
        }
      }
    }

    final ranked = [
      for (final MapEntry(:key, :value) in byKey.entries)
        if (value > 0) (key: key, amountMinor: value),
    ]..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));
    final slices = ranked.length <= maxSlices
        ? ranked
        : [
            ...ranked.take(maxSlices - 1),
            (
              key: const OtherSlice(),
              amountMinor: ranked
                  .skip(maxSlices - 1)
                  .fold(0, (sum, s) => sum + s.amountMinor),
            ),
          ];

    final shown = today.isBefore(window.end)
        ? window.start.daysUntil(today) + 1
        : window.days;
    return SpendingChart(
      window: window,
      slices: slices,
      totalMinor: byKey.values.fold(0, (sum, amount) => sum + amount),
      cumulative: _runningTotal(daily.take(shown)),
      previousCumulative: _runningTotal(previousDaily),
    );
  }

  final ChartWindow window;

  /// Largest first. A category whose refunds outweigh its spending has no
  /// slice.
  final List<Slice> slices;

  /// Spending in the window, net of refunds: the figure the day-by-day
  /// line, the months and Home's money out show. A refund counts against
  /// it even when its category has no slice, so it can be less than the
  /// slices add up to.
  final int totalMinor;

  /// Spending to the end of each day of the window, up to today.
  final List<int> cumulative;

  /// The same for each day of the window before.
  final List<int> previousCumulative;

  /// [slice]'s part of the ring, from 0 to 1: its share of the [slices],
  /// which fill the ring between them.
  double shareOf(Slice slice) {
    final shown = slices.fold(0, (sum, s) => sum + s.amountMinor);
    return shown <= 0 ? 0 : slice.amountMinor / shown;
  }

  /// Spent so far less what was spent by the same day of the window before;
  /// negative when spending is lower. Null with nothing to compare.
  int? get changeToDateMinor {
    if (cumulative.isEmpty || previousCumulative.isEmpty) return null;
    final day = cumulative.length < previousCumulative.length
        ? cumulative.length
        : previousCumulative.length;
    return cumulative.last - previousCumulative[day - 1];
  }

  bool get hasData =>
      slices.isNotEmpty || previousCumulative.any((total) => total != 0);
}

/// The spending in [entry], split into fees and the rest, as Insights counts
/// it: spending net of refunds, plus every fee. With the space's [journal]
/// (decision 0018, stage 4), both are what [entry]'s journal entry posts:
/// its category's spending, and every fee and Fuliza charge in it.
List<(SliceKey, int)> spendingPartsOf(
  LedgerEntry entry,
  FulizaLedger fuliza, {
  JournalBalances? journal,
}) {
  final category = entry.categoryId == null
      ? const UncategorisedSlice()
      : CategorySlice(entry.categoryId!);
  if (journal?.partsOf(entry) case final posted?) {
    final fees = posted.allFeesMinor + (entry.exchangeCostMinor ?? 0);
    return [
      if (fees != 0) (const FeesSlice(), fees),
      if (posted.spendingMinor != 0) (category, posted.spendingMinor),
    ];
  }
  final parts = <(SliceKey, int)>[];
  if (feeOf(entry) > 0) parts.add((const FeesSlice(), entry.feeMinor));
  // What an own transfer across currencies cost to exchange; a gain lowers
  // fees.
  final exchange = entry.exchangeCostMinor ?? 0;
  if (exchange != 0) parts.add((const FeesSlice(), exchange));
  switch (roleOf(entry)) {
    case LedgerRole.spending:
      parts.add((category, entry.amountMinor));
    case LedgerRole.fee:
      parts.add((const FeesSlice(), entry.amountMinor));
    case LedgerRole.debtRepayment:
      final fee = fuliza.feeOf(entry);
      if (fee > 0) parts.add((const FeesSlice(), fee));
    case LedgerRole.reversal when entry.isInflow:
      parts.add((category, -entry.amountMinor));
    case _:
      break;
  }
  return parts;
}

/// The income in [entry], by its category: money in less money given
/// back, as Insights counts it with money in chosen.
List<(SliceKey, int)> incomePartsOf(LedgerEntry entry) {
  final amount = incomeOf(entry);
  if (amount == 0) return const [];
  final key = entry.categoryId == null
      ? const UncategorisedSlice()
      : CategorySlice(entry.categoryId!);
  return [(key, amount)];
}

List<int> _runningTotal(Iterable<int> daily) {
  var total = 0;
  return [for (final amount in daily) total += amount];
}
