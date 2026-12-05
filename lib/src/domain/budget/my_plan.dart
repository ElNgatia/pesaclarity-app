import '../forecast/cash_flow_forecast.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../plan/month_plan.dart';
import '../time/calendar.dart';
import 'until_next_money.dart';

/// Days of history behind a protected category's usual spend: eight weeks.
const protectWindowDays = 56;

/// How long the until-next-money plan must last.
enum PlanEnd {
  /// The day before money comes in: the plan as it always was.
  beforeMoney,

  /// A day the person picked on the calendar.
  pickedDate,
}

/// Where the daily pace comes from.
enum PaceSource {
  /// Learnt from the last weeks of spending: [SpendingPace].
  learnt,

  /// A daily amount the person set.
  own,
}

/// The person's own settings for the until-next-money plan, kept on the
/// phone. The defaults leave the plan as it is without them.
class MyPlanSettings {
  const MyPlanSettings({
    this.end = PlanEnd.beforeMoney,
    this.endDate,
    this.pace = PaceSource.learnt,
    this.ownPaceMinor,
    this.protectedCategoryIds = const {},
  });

  factory MyPlanSettings.fromJson(Map<String, Object?>? json) {
    if (json == null) return const MyPlanSettings();
    T? named<T extends Enum>(List<T> values, Object? name) =>
        values.where((v) => v.name == name).firstOrNull;
    final date = json['endDate'];
    final parts = date is String ? date.split('-') : const <String>[];
    final ids = json['protect'];
    final pace = json['ownPaceMinor'];
    return MyPlanSettings(
      end: named(PlanEnd.values, json['end']) ?? PlanEnd.beforeMoney,
      endDate: parts.length == 3
          ? CalendarDate(
              int.tryParse(parts[0]) ?? 0,
              int.tryParse(parts[1]) ?? 1,
              int.tryParse(parts[2]) ?? 1,
            )
          : null,
      pace: named(PaceSource.values, json['pace']) ?? PaceSource.learnt,
      ownPaceMinor: pace is int ? pace : null,
      protectedCategoryIds: {
        if (ids is List)
          for (final id in ids)
            if (id is int) id,
      },
    );
  }

  final PlanEnd end;

  /// The last day the plan covers, with [PlanEnd.pickedDate].
  final CalendarDate? endDate;
  final PaceSource pace;

  /// The daily pace the person set, with [PaceSource.own].
  final int? ownPaceMinor;

  /// Categories whose usual spend is set aside first, besides bills.
  final Set<int> protectedCategoryIds;

  Map<String, Object?> toJson() => {
    'end': end.name,
    if (endDate != null) 'endDate': endDate.toString(),
    'pace': pace.name,
    if (ownPaceMinor != null) 'ownPaceMinor': ownPaceMinor,
    'protect': (protectedCategoryIds.toList()..sort()),
  };

  MyPlanSettings copyWith({
    PlanEnd? end,
    CalendarDate? endDate,
    PaceSource? pace,
    int? ownPaceMinor,
    Set<int>? protectedCategoryIds,
  }) => MyPlanSettings(
    end: end ?? this.end,
    endDate: endDate ?? this.endDate,
    pace: pace ?? this.pace,
    ownPaceMinor: ownPaceMinor ?? this.ownPaceMinor,
    protectedCategoryIds: protectedCategoryIds ?? this.protectedCategoryIds,
  );

  /// The picked last day, when it applies on [today]. A day already past
  /// falls back to the day before money comes in.
  CalendarDate? lastDayOn(CalendarDate today) {
    final date = endDate;
    if (end != PlanEnd.pickedDate || date == null) return null;
    return date.isBefore(today) ? null : date;
  }

  /// The person's own pace, the same every day; null to use the learnt one.
  SpendingPace? get ownPace {
    final own = ownPaceMinor;
    if (pace != PaceSource.own || own == null || own <= 0) return null;
    return SpendingPace(weekdayMinor: own, weekendMinor: own);
  }

  /// The pace to plan with: the person's own, or [learnt].
  SpendingPace paceFrom(SpendingPace learnt) => ownPace ?? learnt;
}

/// The average day's spend across the week at [pace].
int dailyPaceMinor(SpendingPace pace) =>
    (pace.weekdayMinor * 5 + pace.weekendMinor * 2) ~/ 7;

/// The usual daily spend in each of [categoryIds]: spending less refunds
/// over the [protectWindowDays] before [today], from [historyFrom] at the
/// earliest. Fees are left out, as they belong to no category.
Map<int, int> usualDailySpend(
  Iterable<LedgerEntry> entries, {
  required CalendarDate today,
  required Set<int> categoryIds,
  CalendarDate? historyFrom,
}) {
  var start = today.addDays(-protectWindowDays);
  if (historyFrom != null && historyFrom.isAfter(start)) start = historyFrom;
  final days = start.daysUntil(today);
  final spent = {for (final id in categoryIds) id: 0};
  if (days <= 0) return spent;
  for (final e in entries) {
    final id = e.categoryId;
    if (id == null || !spent.containsKey(id)) continue;
    if (e.date.isBefore(start) || !e.date.isBefore(today)) continue;
    final role = roleOf(e);
    if (role == LedgerRole.spending) spent[id] = spent[id]! + e.amountMinor;
    if (role == LedgerRole.reversal && e.isInflow) {
      spent[id] = spent[id]! - e.amountMinor;
    }
  }
  return {
    for (final MapEntry(:key, :value) in spent.entries)
      key: value <= 0 ? 0 : value ~/ days,
  };
}

/// The usual daily spend of [categoryIds] together, from [usualDaily].
int protectedDailyMinor(Map<int, int> usualDaily, Set<int> categoryIds) =>
    categoryIds.fold(0, (sum, id) => sum + (usualDaily[id] ?? 0));

/// Where My plan's idea of the next money comes from.
enum MoneyComesInSource {
  /// A dated income line in Plan, such as a salary.
  planLine,

  /// A steady rhythm learnt from messages.
  rhythm,

  /// No fixed day: planned a week at a time.
  rolling,

  /// Nothing expected soon.
  none,
}

/// When money comes in, as the plan already knows it.
class MoneyComesIn {
  const MoneyComesIn({
    required this.source,
    this.next,
    this.name,
    this.gapDays,
  });

  /// Picks what to show: a dated income line in [plan] first, then the
  /// [basis] the plan runs on, with [next] the next money it expects and
  /// [gapDays] the learnt rhythm.
  factory MoneyComesIn.of({
    required MonthPlan plan,
    required NextMoneyBasis basis,
    required CalendarDate today,
    CalendarDate? next,
    int? gapDays,
  }) {
    final lines = [
      for (final line in plan.incomeLines)
        if (line.dueDate != null) line,
    ]..sort((a, b) => b.amountMinor.compareTo(a.amountMinor));
    final line = lines.firstOrNull;
    if (line != null) {
      final due = line.dueDate!;
      return MoneyComesIn(
        source: MoneyComesInSource.planLine,
        name: line.name,
        // The date the plan runs to wins over the line's own.
        next: basis == NextMoneyBasis.rhythm && next != null
            ? next
            : due.isBefore(today)
            ? CalendarDate(due.year, due.month + 1, due.day)
            : due,
        gapDays: gapDays,
      );
    }
    return switch (basis) {
      NextMoneyBasis.rhythm => MoneyComesIn(
        source: MoneyComesInSource.rhythm,
        next: next,
        gapDays: gapDays,
      ),
      NextMoneyBasis.rolling => const MoneyComesIn(
        source: MoneyComesInSource.rolling,
      ),
      NextMoneyBasis.noDate => const MoneyComesIn(
        source: MoneyComesInSource.none,
      ),
    };
  }

  final MoneyComesInSource source;

  /// The next day money is expected; null without a date.
  final CalendarDate? next;

  /// The Plan line's name, for [MoneyComesInSource.planLine].
  final String? name;

  /// Days between arrivals, for [MoneyComesInSource.rhythm].
  final int? gapDays;

  /// The rhythm in words: "Monthly", "Every 2 weeks", "Every 10 days".
  String? get rhythm {
    final gap = gapDays;
    if (gap == null) {
      return source == MoneyComesInSource.planLine ? 'Monthly' : null;
    }
    if (gap >= 28 && gap <= 31) return 'Monthly';
    if (gap % 7 == 0) return gap == 7 ? 'Weekly' : 'Every ${gap ~/ 7} weeks';
    return 'Every $gap days';
  }
}
