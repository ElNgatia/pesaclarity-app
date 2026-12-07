import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/repositories/daily_amounts_repository.dart';
import '../../../domain/budget/safe_to_spend.dart';
import '../../../domain/budget/until_next_money.dart';
import '../../../domain/income/income_sources.dart';
import '../../../domain/time/calendar.dart';
import '../../income/application/income_providers.dart';
import 'cash_flow_forecast_provider.dart';
import 'safe_to_spend_provider.dart';

/// Which safe to spend Home shows: the month's plan for a salary alone
/// ([monthly]), or what is on hand spread until the next money
/// ([untilNext]) for everyone else. Both null until there is one.
class HomeSafe {
  const HomeSafe({this.monthly, this.untilNext});

  final SafeToSpend? monthly;
  final UntilNextMoney? untilNext;

  /// Today's money is spent, the plan is used up or a payment may not go
  /// through: the support card never asks then.
  bool tight({bool failingCharges = false}) =>
      (monthly != null &&
          (monthly!.isBudgetUsedUp || monthly!.leftTodayMinor <= 0)) ||
      (untilNext != null &&
          !untilNext!.balanceUnknown &&
          (untilNext!.runsOutEarly || untilNext!.leftTodayMinor <= 0)) ||
      failingCharges;
}

final homeSafeProvider = Provider<HomeSafe>((ref) {
  final monthlySafe = ref.watch(safeToSpendTodayProvider).value;
  final sources =
      ref.watch(incomeSourcesProvider).value ?? const IncomeSources({});
  // A salary alone keeps the monthly figure; everyone else plans until the
  // next money.
  final monthly =
      monthlySafe != null &&
          monthlyPlanFits(sources, hasBudget: monthlySafe.budgetMinor > 0)
      ? monthlySafe
      : null;
  return HomeSafe(
    monthly: monthly,
    untilNext: monthly == null ? ref.watch(untilNextMoneyProvider).value : null,
  );
});

/// Whether money is tight today (see [HomeSafe.tight]).
final homeMoneyTightProvider = Provider<bool>((ref) {
  final forecast = ref.watch(cashFlowForecastProvider).value;
  return ref
      .watch(homeSafeProvider)
      .tight(failingCharges: forecast?.failingCharges.isNotEmpty ?? false);
});

/// The daily amount of someone on Home's monthly figure: the month's
/// day-to-day money left at the start of today, spread over the days left
/// in the month, today included. Kept each day as `untilNextMoney` keeps
/// its own, so days within the daily amount, freezes, reminders and the
/// look-back work for them too. Null when Home plans to the next money.
final monthlyDailyAmountProvider = FutureProvider<int?>((ref) async {
  final monthly = ref.watch(homeSafeProvider).monthly;
  if (monthly == null) return null;
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final daily = monthlyDailyMinor(monthly, today);
  await ref.read(dailyAmountsRepositoryProvider).record(today, daily);
  return daily;
});

/// [safe]'s money left at the start of [today] over the days left in the
/// month, today included; never below zero.
int monthlyDailyMinor(SafeToSpend safe, CalendarDate today) {
  final daysLeft = today.daysUntil(today.yearMonth.next.firstDay);
  final left = safe.budgetMinor - safe.spentBeforeTodayMinor;
  return left <= 0 ? 0 : left ~/ daysLeft;
}
