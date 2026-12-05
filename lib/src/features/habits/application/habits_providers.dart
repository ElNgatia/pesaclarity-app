import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/daily_amounts_repository.dart';
import '../../../data/repositories/plan_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/forecast/cash_flow_forecast.dart';
import '../../../domain/habits/habit_settings.dart';
import '../../../domain/habits/no_spend_days.dart';
import '../../../domain/habits/week_check_in.dart';
import '../../../domain/habits/within_daily_amount.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/time/calendar.dart';
import '../../reminders/application/reminders_controller.dart';
import '../../settings/application/week_start_provider.dart';

/// Profile › Habits. A change reschedules the reminders, which carry the
/// Sunday check-in notification.
class HabitSettingsController extends AsyncNotifier<HabitSettings> {
  static const settingsKey = 'habits.settings';

  @override
  Future<HabitSettings> build() async => HabitSettings.fromJson(
    await ref.watch(appSettingsRepositoryProvider).readJson(settingsKey),
  );

  Future<void> change(HabitSettings Function(HabitSettings) update) async {
    final next = update(state.value ?? await future);
    await ref
        .read(appSettingsRepositoryProvider)
        .writeJson(settingsKey, next.toJson());
    state = AsyncData(next);
    await ref.read(reminderSyncProvider).sync();
  }
}

final habitSettingsProvider =
    AsyncNotifierProvider<HabitSettingsController, HabitSettings>(
      HabitSettingsController.new,
    );

/// Cash under this, in minor units, does not break a no-spend day; 0 is
/// off. Kept on the phone with the habit settings, so a change works the
/// streaks out again at once.
final smallCashMinorProvider = FutureProvider<int>(
  (ref) async => (await ref.watch(habitSettingsProvider.future)).smallCashMinor,
);

/// What the habits read: the records back far enough for a streak and
/// four usual weeks, Plan's bills and the cash accounts.
class _HabitRecords {
  const _HabitRecords({
    required this.today,
    required this.entries,
    required this.historyFrom,
    required this.scheduledIds,
    required this.cashIds,
  });

  final CalendarDate today;
  final List<LedgerEntry> entries;
  final CalendarDate historyFrom;
  final Set<int> scheduledIds;
  final Set<int> cashIds;
}

final _habitRecordsProvider = FutureProvider<_HabitRecords?>((ref) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final accounts = [
    for (final a in await ref.watch(accountsRepositoryProvider).openings())
      if (!a.isSavings) a,
  ];
  if (accounts.isEmpty) return null;
  var opened = accounts.first.openingDate;
  for (final a in accounts) {
    if (a.openingDate.isBefore(opened)) opened = a.openingDate;
  }
  final from = today.addDays(-noSpendLookBackDays);
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(
        from: from.startInstant,
        to: today.addDays(1).startInstant,
        dayToDayOnly: true,
      );
  final plan = await ref
      .watch(planRepositoryProvider)
      .monthPlan(today.yearMonth);
  return _HabitRecords(
    today: today,
    entries: entries,
    historyFrom: CalendarDate.local(opened),
    scheduledIds: scheduledCategoryIds(plan),
    cashIds: {
      for (final a in accounts)
        if (a.type == AccountType.cash) a.id,
    },
  );
});

/// No-spend days this week, the streak and the month's count; null
/// without day-to-day accounts.
final noSpendDaysProvider = FutureProvider<NoSpendDays?>((ref) async {
  final records = await ref.watch(_habitRecordsProvider.future);
  if (records == null) return null;
  final smallCash = await ref.watch(smallCashMinorProvider.future);
  return NoSpendDays.of(
    records.entries,
    today: records.today,
    historyFrom: records.historyFrom,
    scheduledCategoryIds: records.scheduledIds,
    cashAccountIds: records.cashIds,
    weekStartsOn: ref.watch(weekStartsOnProvider),
    smallCashMinor: smallCash,
  );
});

/// The week in three lines, worked out on the phone; null without
/// day-to-day accounts.
final weekCheckInProvider = FutureProvider<WeekCheckIn?>((ref) async {
  final records = await ref.watch(_habitRecordsProvider.future);
  final noSpend = await ref.watch(noSpendDaysProvider.future);
  if (records == null || noSpend == null) return null;
  return WeekCheckIn.of(
    records.entries,
    today: records.today,
    noSpend: noSpend,
    scheduledCategoryIds: records.scheduledIds,
  );
});

/// Days within the daily amount, judged against the amount kept for each
/// day. Spending is measured as Home's spent today: moves between the
/// person's own accounts, Fuliza, lending, bills in Plan and hidden rows
/// are left out. Null until a day has a kept amount.
final withinDailyAmountProvider = FutureProvider<WithinDailyAmount?>((
  ref,
) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final from = today.addDays(-withinLookBackDays);
  final amounts = await ref
      .watch(dailyAmountsRepositoryProvider)
      .between(from, today.addDays(1));
  if (amounts.isEmpty) return null;
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(
        from: from.startInstant,
        to: today.addDays(1).startInstant,
      );
  final plans = ref.watch(planRepositoryProvider);
  final scheduled = <YearMonth, Set<int>>{};
  for (var m = from.yearMonth; m.compareTo(today.yearMonth) <= 0; m = m.next) {
    scheduled[m] = scheduledCategoryIds(await plans.monthPlan(m));
  }
  final spent = <CalendarDate, int>{};
  for (final e in entries) {
    final ids = scheduled[e.date.yearMonth] ?? const <int>{};
    spent[e.date] = (spent[e.date] ?? 0) + paceSpendOf(e, ids);
  }
  return WithinDailyAmount.of(
    today: today,
    from: from,
    spent: spent,
    amounts: amounts,
  );
});

/// The milestones (see [withinMilestones]) already shown, each once.
class WithinMilestonesController extends AsyncNotifier<Set<int>> {
  static const settingsKey = 'habits.withinMilestonesShown';

  @override
  Future<Set<int>> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    final list = json?['shown'];
    return {
      if (list is List)
        for (final m in list)
          if (m is int) m,
    };
  }

  /// Notes [milestone] as shown, so its card does not come back.
  Future<void> markShown(int milestone) async {
    final next = {...state.value ?? await future, milestone};
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      'shown': next.toList()..sort(),
    });
    state = AsyncData(next);
  }
}

final withinMilestonesProvider =
    AsyncNotifierProvider<WithinMilestonesController, Set<int>>(
      WithinMilestonesController.new,
    );

/// The day of the last freeze whose note was shown, so the note shows
/// once, the morning after.
class FreezeNotedController extends AsyncNotifier<CalendarDate?> {
  static const settingsKey = 'habits.freezeNoted';

  @override
  Future<CalendarDate?> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    final day = json?['day'];
    if (day is! String) return null;
    final parts = day.split('-').map(int.tryParse).toList();
    if (parts.length != 3 || parts.contains(null)) return null;
    return CalendarDate(parts[0]!, parts[1]!, parts[2]!);
  }

  Future<void> markNoted(CalendarDate day) async {
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      'day': '${day.year}-${day.month}-${day.day}',
    });
    state = AsyncData(day);
  }
}

final freezeNotedProvider =
    AsyncNotifierProvider<FreezeNotedController, CalendarDate?>(
      FreezeNotedController.new,
    );
