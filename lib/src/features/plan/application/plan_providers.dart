import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/debts_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/payday_repository.dart';
import '../../../data/repositories/plan_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/plan/month_plan.dart';
import '../../../domain/plan/month_snapshot.dart';
import '../../../domain/plan/payday.dart';
import '../../../domain/plan/plan_groups.dart';
import '../../../domain/plan/plan_inputs.dart' as plan;
import '../../../domain/plan/surplus_split.dart';
import '../../../domain/time/calendar.dart';
import '../../debts/application/debts_overview_provider.dart';
import '../../home/application/cash_flow_forecast_provider.dart';
import '../../home/application/safe_to_spend_provider.dart';
import 'month_close.dart';

/// Today's month in Nairobi.
final currentMonthProvider = Provider<YearMonth>(
  (ref) => YearMonth.local(ref.watch(clockProvider)()),
);

/// The month Plan is showing; starts on the current month.
class PlanMonth extends Notifier<YearMonth> {
  @override
  YearMonth build() => ref.watch(currentMonthProvider);

  void show(YearMonth month) => state = month;
}

final planMonthProvider = NotifierProvider<PlanMonth, YearMonth>(PlanMonth.new);

/// Freezes every month that ended since the last snapshot, carrying unpaid
/// bills forward as arrears. Runs once per app session; Plan waits on it.
final monthCloseProvider = FutureProvider<List<YearMonth>>((ref) async {
  final repository = ref.watch(planRepositoryProvider);
  final now = ref.watch(clockProvider)();
  final first = await repository.firstPlanMonth();
  if (first == null) return const [];
  return closeFinishedMonths(
    plan: repository,
    transactions: ref.watch(transactionsRepositoryProvider),
    firstMonth: first,
    now: now,
    journal: await readJournal(ref),
  );
});

/// Takes arrears for bills that turn out to have been paid out of the next
/// month's plan, after each change to the ledger: money can reach a closed
/// month after it was frozen (see [settleCarriedArrears]). Plan waits on it.
final carriedArrearsProvider = FutureProvider<void>((ref) async {
  ref.watch(ledgerChangesProvider);
  await ref.watch(monthCloseProvider.future);
  final plan = ref.watch(planRepositoryProvider);
  final transactions = ref.watch(transactionsRepositoryProvider);
  final journal = await readJournal(ref);
  // All of it or none: an arrear lowered in one month changes the next.
  await ref
      .watch(appDatabaseProvider)
      .transaction(
        () => settleCarriedArrears(
          plan: plan,
          transactions: transactions,
          journal: journal,
        ),
      );
});

/// Every category, by name, for labels and the bill form.
final planCategoriesProvider = StreamProvider<List<Category>>(
  (ref) => ref.watch(categoriesRepositoryProvider).watchAll(),
);

/// One month of Plan: the plan against actuals, its groups and surplus, and
/// the frozen results once the month is closed.
class PlanView {
  const PlanView({
    required this.review,
    required this.groups,
    required this.surplus,
    required this.debtShareBasisPoints,
    required this.hasDebt,
    this.snapshot,
  });

  final MonthReview review;
  final List<PlanGroupTotal> groups;
  final SurplusSplit surplus;
  final int debtShareBasisPoints;
  final bool hasDebt;

  /// Set when the month is closed; its figures are what Plan shows then.
  final MonthSnapshot? snapshot;

  MonthPlan get plan => review.plan;

  bool get isClosed => snapshot != null;

  /// Category rows to show: frozen results for a closed month, live
  /// progress otherwise.
  List<CategoryRow> get categoryRows {
    final frozen = snapshot;
    if (frozen == null) {
      return [
        for (final c in review.categories)
          CategoryRow(
            categoryId: c.categoryId,
            plannedMinor: c.plannedMinor,
            actualMinor: c.actualMinor,
            status: c.status,
          ),
      ];
    }
    return [
      for (final c in frozen.categories)
        CategoryRow(
          categoryId: c.categoryId,
          plannedMinor: c.plannedMinor,
          actualMinor: c.actualMinor,
          status: c.actualMinor > c.plannedMinor
              ? PlanStatus.over
              : c.actualMinor >= c.plannedMinor
              ? PlanStatus.done
              : PlanStatus.inProgress,
        ),
    ];
  }
}

/// One line of the by-category list.
class CategoryRow {
  const CategoryRow({
    required this.categoryId,
    required this.plannedMinor,
    required this.actualMinor,
    required this.status,
  });

  final int? categoryId;
  final int plannedMinor;
  final int actualMinor;
  final PlanStatus status;
}

final planViewProvider = FutureProvider.family<PlanView, YearMonth>((
  ref,
  month,
) async {
  // Spent and paid follow every change to the ledger.
  ref.watch(ledgerChangesProvider);
  await ref.watch(carriedArrearsProvider.future);
  final repository = ref.watch(planRepositoryProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final plan = await repository.monthPlan(month);
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(from: month.startInstant, to: month.endInstant);
  final review = MonthReview.of(plan, entries, journal: await readJournal(ref));
  final debts = await ref.watch(debtsRepositoryProvider).debts(today: today);
  final hasDebt =
      debts.any((d) => d.balanceMinor > 0) ||
      (plan.plannedByType[CategoryType.debt] ?? 0) > 0;
  final share = await repository.surplusDebtShareBasisPoints();

  return PlanView(
    review: review,
    groups: plannedGroups(plan),
    surplus: SurplusSplit.of(
      expectedIncomeMinor: plan.expectedIncomeMinor,
      plannedOutgoingMinor: plan.plannedOutgoingMinor,
      hasDebt: hasDebt,
      debtShareBasisPoints: share,
    ),
    debtShareBasisPoints: share,
    hasDebt: hasDebt,
    snapshot: await repository.snapshot(month),
  );
});

/// This month's payday and its proposed checklist, with what is ticked.
class PaydayProposal {
  const PaydayProposal({
    required this.month,
    required this.payday,
    required this.checklist,
    required this.ticked,
    required this.isDismissed,
  });

  final YearMonth month;
  final Payday payday;
  final PaydayChecklist checklist;
  final Set<String> ticked;
  final bool isDismissed;

  bool get isComplete => checklist.isComplete(ticked);

  /// Whether to offer the checklist on Plan and Home.
  bool get shouldOffer =>
      !isDismissed && !isComplete && checklist.tasks.isNotEmpty;
}

/// The payday autopilot: null outside the days after this month's payday.
final paydayProvider = FutureProvider<PaydayProposal?>((ref) async {
  ref.watch(ledgerChangesProvider);
  await ref.watch(carriedArrearsProvider.future);
  final now = ref.watch(clockProvider)();
  final today = CalendarDate.local(now);
  final month = today.yearMonth;
  final repository = ref.watch(planRepositoryProvider);
  final plan = await repository.monthPlan(month);
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(
        from: month.startInstant,
        to: today.addDays(1).startInstant,
      );
  final payday = detectPayday(plan: plan, entries: entries, today: today);
  if (payday == null) return null;

  final debtsRepository = ref.watch(debtsRepositoryProvider);
  final preference = await ref.watch(debtPreferenceProvider.future);
  final checklist = PaydayChecklist.propose(
    review: MonthReview.of(plan, entries, journal: await readJournal(ref)),
    incomeMinor: payday.amountMinor,
    debts: await debtsRepository.debts(today: today),
    strategy: preference.strategy,
    customOrder: preference.customOrder,
    debtShareBasisPoints: await repository.surplusDebtShareBasisPoints(),
  );
  final store = ref.watch(paydayRepositoryProvider);
  return PaydayProposal(
    month: month,
    payday: payday,
    checklist: checklist,
    ticked: await store.ticked(month),
    isDismissed: await store.isDismissed(month),
  );
});

/// Reloads everything that reads the plan after an edit.
void refreshPlan(WidgetRef ref) {
  ref.invalidate(planViewProvider);
  ref.invalidate(paydayProvider);
  ref.invalidate(safeToSpendTodayProvider);
  ref.invalidate(cashFlowForecastProvider);
}

/// What the person does with the plan and the payday checklist. Each is
/// the repository's own step (see [PlanRepository] and [PaydayRepository]);
/// the screens ask for it here, and reload with [refreshPlan] after.
class PlanActions {
  PlanActions(this._ref);

  final Ref _ref;

  PlanRepository get _plan => _ref.read(planRepositoryProvider);

  /// Recurring bill [id], to edit; null when it is gone.
  Future<plan.RecurringBill?> recurringBill(int id) => _plan.recurringBill(id);

  /// Adds a recurring bill, or updates the one with [id]; its id.
  Future<int> saveRecurring({
    int? id,
    required String name,
    required int? categoryId,
    required int amountMinor,
    required RecurrenceFrequency frequency,
    required CalendarDate startDate,
    CalendarDate? endDate,
  }) => _plan.saveRecurring(
    id: id,
    name: name,
    categoryId: categoryId,
    amountMinor: amountMinor,
    frequency: frequency,
    startDate: startDate,
    endDate: endDate,
  );

  /// Stops recurring bill [id] from [from] onwards.
  Future<void> stopRecurring(int id, {required YearMonth from}) =>
      _plan.stopRecurring(id, from: from);

  /// Adds a one-off or arrear, or updates the one with the item's id; its
  /// id.
  Future<int> saveBudgetItem(plan.BudgetItem item) =>
      _plan.saveBudgetItem(item);

  /// Deletes one-off or arrear [id].
  Future<void> deleteBudgetItem(int id) => _plan.deleteBudgetItem(id);

  /// The share of a surplus that goes to debt, in basis points.
  Future<void> setSurplusDebtShareBasisPoints(int basisPoints) =>
      _plan.setSurplusDebtShareBasisPoints(basisPoints);

  /// Ticks payday task [taskKey] in [month] on or off.
  Future<void> setPaydayTicked(
    YearMonth month,
    String taskKey, {
    required bool done,
  }) => _ref.read(paydayRepositoryProvider).setTicked(month, taskKey, done);

  /// "Hide until next payday" for [month].
  Future<void> dismissPayday(YearMonth month) =>
      _ref.read(paydayRepositoryProvider).dismiss(month);
}

final planActionsProvider = Provider<PlanActions>(PlanActions.new);
