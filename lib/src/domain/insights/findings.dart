import '../../core/money/money.dart';
import '../books/journal_balances.dart';
import '../ledger/activity_feed.dart';
import '../ledger/fuliza.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_totals.dart';
import '../time/calendar.dart';
import 'spending_charts.dart';

/// The smallest change in a category, in minor units, worth a finding.
const categoryFindingMinMinor = 50000;

/// One thing that changed this month, compared with the same days of last
/// month, and the transactions behind it.
sealed class Finding {
  const Finding({
    required this.nowMinor,
    required this.changeMinor,
    this.from,
    this.to,
  });

  /// The days looked at, both included; this month to today when null.
  final CalendarDate? from;
  final CalendarDate? to;

  ActivityFilter _range(CalendarDate today) => from == null || to == null
      ? _monthSoFar(today)
      : ActivityFilter(from: from, to: to);

  /// This month so far.
  final int nowMinor;

  /// [nowMinor] less the same days of last month.
  final int changeMinor;

  /// Activity showing the transactions behind this finding.
  ActivityFilter filterFor(CalendarDate today);
}

/// Spending in one category, or without one, moved the most.
final class CategoryFinding extends Finding {
  const CategoryFinding({
    required this.slice,
    required super.nowMinor,
    required super.changeMinor,
    super.from,
    super.to,
  });

  /// A [CategorySlice] or [UncategorisedSlice].
  final SliceKey slice;

  @override
  ActivityFilter filterFor(CalendarDate today) {
    final month = _range(today);
    final s = slice;
    return s is CategorySlice
        ? month.copyWith(categoryId: () => s.categoryId)
        : month.copyWith(uncategorised: true);
  }
}

/// Fees this month.
final class FeesFinding extends Finding {
  const FeesFinding({
    required super.nowMinor,
    required super.changeMinor,
    super.from,
    super.to,
  });

  @override
  ActivityFilter filterFor(CalendarDate today) =>
      _range(today).copyWith(type: ActivityType.fees);
}

/// Money in this month.
final class IncomeFinding extends Finding {
  const IncomeFinding({
    required super.nowMinor,
    required super.changeMinor,
    super.from,
    super.to,
  });

  @override
  ActivityFilter filterFor(CalendarDate today) =>
      _range(today).copyWith(type: ActivityType.moneyIn);
}

ActivityFilter _monthSoFar(CalendarDate today) =>
    ActivityFilter(from: today.yearMonth.firstDay, to: today);

/// Up to three findings for the month to [today]: the category that moved
/// most, fees and money in, each against the same days of last month.
///
/// With the space's [journal], spending and fees are what each entry's
/// journal entry posts (see [spendingPartsOf]).
///
/// With [window] and [previous], the days of [window] up to [today]
/// against as many days from the start of [previous] (all of it once
/// [window] is over); with [moneyIn], the category that moved is one of
/// money in.
List<Finding> findingsFor(
  Iterable<LedgerEntry> history, {
  required CalendarDate today,
  String? currency,
  JournalBalances? journal,
  ChartWindow? window,
  ChartWindow? previous,
  bool moneyIn = false,
}) {
  currency ??= BaseCurrency.code;
  final all = history.where((e) => e.currency == currency).toList();
  final fuliza = FulizaLedger.of(all);

  final CalendarDate start;
  final CalendarDate end;
  final CalendarDate lastStart;
  final CalendarDate lastEnd;
  if (window != null && previous != null) {
    start = window.start;
    end = today.isBefore(window.end) ? today.addDays(1) : window.end;
    lastStart = previous.start;
    final days = start.daysUntil(end);
    lastEnd = days < previous.days ? lastStart.addDays(days) : previous.end;
  } else {
    start = today.yearMonth.firstDay;
    end = today.addDays(1);
    final lastMonth = today.yearMonth.previous;
    lastStart = lastMonth.firstDay;
    final lastDays = today.day < lastMonth.dayCount
        ? today.day
        : lastMonth.dayCount;
    lastEnd = lastStart.addDays(lastDays);
  }
  final ranged = window != null;
  final from = ranged ? start : null;
  final to = ranged ? end.addDays(-1) : null;

  bool inRange(CalendarDate d, CalendarDate from, CalendarDate to) =>
      !d.isBefore(from) && d.isBefore(to);

  final now = <SliceKey, int>{};
  final before = <SliceKey, int>{};
  for (final entry in all) {
    final date = entry.date;
    final Map<SliceKey, int> bucket;
    if (inRange(date, start, end)) {
      bucket = now;
    } else if (inRange(date, lastStart, lastEnd)) {
      bucket = before;
    } else {
      continue;
    }
    for (final (key, amount)
        in moneyIn
            ? incomePartsOf(entry)
            : spendingPartsOf(entry, fuliza, journal: journal)) {
      bucket[key] = (bucket[key] ?? 0) + amount;
    }
  }

  final findings = <Finding>[];

  CategoryFinding? biggest;
  for (final key in {...now.keys, ...before.keys}) {
    if (key is! CategorySlice && key is! UncategorisedSlice) continue;
    final change = (now[key] ?? 0) - (before[key] ?? 0);
    if (change.abs() < categoryFindingMinMinor) continue;
    if (biggest == null || change.abs() > biggest.changeMinor.abs()) {
      biggest = CategoryFinding(
        slice: key,
        nowMinor: now[key] ?? 0,
        changeMinor: change,
        from: from,
        to: to,
      );
    }
  }
  if (biggest != null) findings.add(biggest);

  const fees = FeesSlice();
  final feesNow = now[fees] ?? 0;
  if (feesNow > 0) {
    findings.add(
      FeesFinding(
        nowMinor: feesNow,
        changeMinor: feesNow - (before[fees] ?? 0),
        from: from,
        to: to,
      ),
    );
  }

  int income(CalendarDate from, CalendarDate to) => LedgerTotals.of(
    all,
    from: from.startInstant,
    to: to.startInstant,
    currency: currency,
    journal: journal,
  ).moneyInMinor;
  final incomeNow = income(start, end);
  final incomeBefore = income(lastStart, lastEnd);
  if (incomeNow > 0 || incomeBefore > 0) {
    findings.add(
      IncomeFinding(
        nowMinor: incomeNow,
        changeMinor: incomeNow - incomeBefore,
        from: from,
        to: to,
      ),
    );
  }
  return findings;
}
