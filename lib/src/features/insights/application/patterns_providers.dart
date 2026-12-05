import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/goals_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/enums.dart';
import '../../../domain/goals/savings_goal.dart';
import '../../../domain/insights/spending_patterns.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/time/calendar.dart';
import '../../settings/application/week_start_provider.dart';

/// The last year of entries, up to today, which the patterns read.
final patternEntriesProvider = FutureProvider<List<LedgerEntry>>((ref) {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  return ref
      .watch(transactionsRepositoryProvider)
      .ledgerEntries(
        from: today.yearMonth.addMonths(-12).startInstant,
        to: today.addDays(1).startInstant,
      );
});

/// The week just gone, on the first day of a new week; null otherwise.
final yourWeekProvider = FutureProvider<YourWeek?>((ref) async {
  final today = CalendarDate.local(ref.watch(clockProvider)());
  return yourWeekOf(
    await ref.watch(patternEntriesProvider.future),
    today: today,
    weekStartsOn: ref.watch(weekStartsOnProvider),
  );
});

/// The first day of the last week whose "Your week" card was opened, so
/// its ring empties once seen.
class YourWeekSeen extends AsyncNotifier<CalendarDate?> {
  static const settingsKey = 'patterns.yourWeekSeen';

  @override
  Future<CalendarDate?> build() async {
    final saved = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    return switch (saved?['start']) {
      final int key => CalendarDate(key ~/ 10000, key ~/ 100 % 100, key % 100),
      _ => null,
    };
  }

  /// Marks the week starting [start] as seen.
  Future<void> seen(CalendarDate start) async {
    state = AsyncData(start);
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      'start': start.year * 10000 + start.month * 100 + start.day,
    });
  }
}

final yourWeekSeenProvider = AsyncNotifierProvider<YourWeekSeen, CalendarDate?>(
  YourWeekSeen.new,
);

/// Payees on repeat last month, for Insights.
final onRepeatProvider = FutureProvider<(YearMonth, List<RepeatPayee>)>((
  ref,
) async {
  final month = CalendarDate.local(ref.watch(clockProvider)())
      .yearMonth
      .previous;
  return (
    month,
    onRepeat(await ref.watch(patternEntriesProvider.future), month: month),
  );
});

/// The dearest day of the week lately, for Home's "For you".
final dearestWeekdayProvider = FutureProvider<DearestWeekday?>((ref) async {
  final today = CalendarDate.local(ref.watch(clockProvider)());
  return dearestWeekdayOf(
    await ref.watch(patternEntriesProvider.future),
    today: today,
  );
});

/// The goal being saved for that is furthest along and not yet reached;
/// null when none is active.
final leadGoalProvider = FutureProvider<SavingsGoal?>((ref) async {
  ref.watch(ledgerChangesProvider);
  final goals = [
    for (final g in await ref.watch(goalsRepositoryProvider).goals())
      if (g.status == GoalStatus.active && !g.isReached) g,
  ]..sort((a, b) => b.progress.compareTo(a.progress));
  return goals.firstOrNull;
});
