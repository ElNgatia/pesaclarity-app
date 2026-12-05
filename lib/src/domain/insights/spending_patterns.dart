import '../ledger/activity_feed.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';

/// Patterns read from spending for Home, Insights and Activity's search:
/// the week just gone, payees paid again and again, the dearest day of the
/// week and the payees a search could mean.

/// Weeks before last week that "usual" averages over.
const usualWeeks = 4;

/// The name a payment is known by: the payee's, else what the message
/// printed. Null when it has neither, such as a fee.
String? patternName(LedgerEntry entry) =>
    entry.payeeName ?? entry.counterpartyName;

/// The day [entry] happened on.
CalendarDate _day(LedgerEntry entry) => CalendarDate.local(entry.occurredAt);

/// The week just gone, shown on the first day of the next: what was spent
/// and what a week usually costs.
class YourWeek {
  const YourWeek({
    required this.start,
    required this.spentMinor,
    required this.usualMinor,
  });

  /// The first day of the week just gone.
  final CalendarDate start;

  /// The last day of the week just gone.
  CalendarDate get end => start.addDays(6);

  final int spentMinor;

  /// The average of the [usualWeeks] weeks before it that had spending;
  /// null with none.
  final int? usualMinor;

  /// How far over (positive) or under (negative) usual, in whole percent;
  /// null without a usual.
  int? get percentVsUsual {
    final usual = usualMinor;
    if (usual == null || usual <= 0) return null;
    return ((spentMinor - usual) * 100 / usual).round();
  }

  /// "12% under usual", "5% over usual" or "About usual".
  String? get vsUsualLabel => switch (percentVsUsual) {
    null => null,
    0 => 'About usual',
    final p when p < 0 => '${-p}% under usual',
    final p => '$p% over usual',
  };
}

/// The week before the one [today] is in, when [today] is the week's first
/// day and something was spent in it; null on other days.
YourWeek? yourWeekOf(
  Iterable<LedgerEntry> entries, {
  required CalendarDate today,
  int? weekStartsOn,
}) {
  final thisWeek = startOfWeek(today, weekStartsOn);
  if (thisWeek != today) return null;
  final start = today.addDays(-7);
  final weeks = List.filled(usualWeeks + 1, 0);
  for (final e in entries) {
    final spent = spendingOf(e);
    if (spent == 0) continue;
    final back = _day(e).daysUntil(today);
    if (back < 1) continue;
    final week = (back - 1) ~/ 7;
    if (week < weeks.length) weeks[week] += spent;
  }
  if (weeks.first <= 0) return null;
  final before = [
    for (final w in weeks.skip(1))
      if (w > 0) w,
  ];
  return YourWeek(
    start: start,
    spentMinor: weeks.first,
    usualMinor: before.isEmpty
        ? null
        : before.reduce((a, b) => a + b) ~/ before.length,
  );
}

/// A payee paid again and again in a month.
class RepeatPayee {
  const RepeatPayee({
    required this.name,
    required this.count,
    required this.totalMinor,
    required this.previousCount,
    this.monthlySince,
  });

  final String name;

  /// Payments in the month, and in the month before.
  final int count;
  final int previousCount;
  final int totalMinor;

  /// For a payee paid once a month, every month for [regularMonths] or
  /// more: the first of those months. Such a payment is worth a second
  /// look ("Still using?").
  final YearMonth? monthlySince;

  bool get isRegular => monthlySince != null;

  /// Whether it was paid more often than the month before.
  bool get isUp => count > previousCount && previousCount > 0;
}

/// Months in a row a once-a-month payment needs to count as regular.
const regularMonths = 3;

/// Payments in a month that make a payee "on repeat".
const repeatCount = 3;

/// The payees on repeat in [month]: regular monthly ones first, then those
/// paid [repeatCount] times or more, most often first. [entries] should
/// reach back a year for [RepeatPayee.monthlySince].
List<RepeatPayee> onRepeat(
  Iterable<LedgerEntry> entries, {
  required YearMonth month,
  int limit = 3,
}) {
  // Payments and their total by payee, by month.
  final counts = <String, Map<YearMonth, int>>{};
  final totals = <String, int>{};
  for (final e in entries) {
    final spent = spendingOf(e);
    final name = patternName(e);
    if (spent <= 0 || name == null) continue;
    final at = _day(e).yearMonth;
    if (at.compareTo(month) > 0) continue;
    final byMonth = counts.putIfAbsent(name, () => {});
    byMonth[at] = (byMonth[at] ?? 0) + 1;
    if (at == month) totals[name] = (totals[name] ?? 0) + spent;
  }
  final found = <RepeatPayee>[];
  for (final MapEntry(key: name, value: byMonth) in counts.entries) {
    final count = byMonth[month] ?? 0;
    if (count == 0) continue;
    var since = month;
    while (byMonth[since.previous] == 1) {
      since = since.previous;
    }
    final regular = count == 1 && since.monthsUntil(month) + 1 >= regularMonths;
    if (!regular && count < repeatCount) continue;
    found.add(
      RepeatPayee(
        name: name,
        count: count,
        totalMinor: totals[name] ?? 0,
        previousCount: byMonth[month.previous] ?? 0,
        monthlySince: regular ? since : null,
      ),
    );
  }
  found.sort((a, b) {
    if (a.isRegular != b.isRegular) return a.isRegular ? -1 : 1;
    final byCount = b.count.compareTo(a.count);
    return byCount != 0 ? byCount : b.totalMinor.compareTo(a.totalMinor);
  });
  return found.take(limit).toList();
}

/// The day of the week that costs most against the one that costs least.
class DearestWeekday {
  const DearestWeekday({
    required this.dearest,
    required this.cheapest,
    required this.times,
  });

  /// Weekdays as [DateTime.monday] to [DateTime.sunday].
  final int dearest;
  final int cheapest;

  /// How many times [cheapest] [dearest] costs, to one decimal.
  final double times;

  /// `2×` or `1.5×`.
  String get timesLabel {
    final text = times.toStringAsFixed(1);
    return '${text.endsWith('.0') ? text.substring(0, text.length - 2) : text}×';
  }
}

/// Weeks [dearestWeekdayOf] reads.
const weekdayWeeks = 8;

/// The dearest weekday over the [weekdayWeeks] weeks before [today], when
/// it costs at least half as much again as the cheapest one that had any
/// spending; null otherwise.
DearestWeekday? dearestWeekdayOf(
  Iterable<LedgerEntry> entries, {
  required CalendarDate today,
}) {
  final from = today.addDays(-7 * weekdayWeeks);
  final sums = <int, int>{};
  for (final e in entries) {
    final spent = spendingOf(e);
    final day = _day(e);
    if (spent <= 0 || day.isBefore(from) || !day.isBefore(today)) continue;
    sums[day.weekday] = (sums[day.weekday] ?? 0) + spent;
  }
  if (sums.length < 2) return null;
  final sorted = sums.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final times = sorted.first.value / sorted.last.value;
  if (times < 1.5) return null;
  return DearestWeekday(
    dearest: sorted.first.key,
    cheapest: sorted.last.key,
    times: (times * 10).round() / 10,
  );
}

/// A payee a search could mean, with how often they were paid.
class PayeeSuggestion {
  const PayeeSuggestion({
    required this.name,
    required this.count,
    required this.totalMinor,
  });

  final String name;
  final int count;

  /// Money out to them.
  final int totalMinor;
}

/// Payees whose name has a word starting with [query], most paid first;
/// with an empty [query], the most paid payees, as searches to try.
List<PayeeSuggestion> payeeSuggestions(
  Iterable<LedgerEntry> entries, {
  required String query,
  int limit = 3,
}) {
  final q = query.trim().toLowerCase();
  final counts = <String, int>{};
  final totals = <String, int>{};
  for (final e in entries) {
    final name = patternName(e);
    if (name == null) continue;
    if (q.isNotEmpty &&
        !name
            .toLowerCase()
            .split(RegExp(r'[\s\-]+'))
            .any((w) => w.startsWith(q))) {
      continue;
    }
    counts[name] = (counts[name] ?? 0) + 1;
    totals[name] = (totals[name] ?? 0) + (e.isInflow ? 0 : e.amountMinor);
  }
  final names = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : a.compareTo(b);
    });
  return [
    for (final name in names.take(limit))
      PayeeSuggestion(
        name: name,
        count: counts[name]!,
        totalMinor: totals[name]!,
      ),
  ];
}

/// How many of [entries] have [query] in their note.
int noteMatches(Iterable<LedgerEntry> entries, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return 0;
  return entries
      .where((e) => e.note?.toLowerCase().contains(q) ?? false)
      .length;
}
