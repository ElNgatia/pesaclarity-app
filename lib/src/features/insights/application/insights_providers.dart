import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/tags_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/books/journal_balances.dart';
import '../../../domain/insights/category_breakdown.dart';
import '../../../domain/insights/findings.dart';
import '../../../domain/insights/first_insight.dart';
import '../../../domain/insights/insights_filter.dart';
import '../../../domain/insights/insights_summary.dart';
import '../../../domain/insights/month_look_back.dart';
import '../../../domain/insights/spending_charts.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/time/calendar.dart';
import '../../settings/application/week_start_provider.dart';
import '../../sms/application/scan_range_provider.dart';

/// What Insights shows: the time, the accounts and money out or in. The
/// charts, breakdowns, totals, findings and the Report all follow it.
class InsightsFilterController extends Notifier<InsightsFilter> {
  @override
  InsightsFilter build() => const InsightsFilter();

  void setTime(InsightsTime time) => state = state.copyWith(time: time);

  /// [ids], or every account when null or empty.
  void setAccounts(Set<int>? ids) => state = state.copyWith(
    accountIds: () => ids == null || ids.isEmpty ? null : {...ids},
  );

  void setFlow(MoneyFlow flow) => state = state.copyWith(flow: flow);

  /// The month [by] months from the one shown (or the one holding the end
  /// of the time shown).
  void stepMonth(int by, CalendarDate today) {
    final w = state.time.window(today);
    final month = state.time.shownMonth(today) ?? w.end.addDays(-1).yearMonth;
    state = state.copyWith(time: InsightsTime.month(month.addMonths(by)));
  }
}

final insightsFilterProvider =
    NotifierProvider<InsightsFilterController, InsightsFilter>(
      InsightsFilterController.new,
    );

/// The days the filter shows and the days compared with, around today.
final insightsWindowProvider =
    Provider<({ChartWindow now, ChartWindow before})>((ref) {
      final filter = ref.watch(insightsFilterProvider);
      final today = CalendarDate.local(ref.watch(clockProvider)());
      final now = filter.time.window(
        today,
        weekStartsOn: ref.watch(weekStartsOnProvider),
      );
      return (now: now, before: filter.time.previous(now));
    });

/// The entries from [from] to [to] on the accounts the filter picked (see
/// [InsightsFilter.onPicked]), with the journal to read them by. A journal
/// posts both sides of a move, so it is left out once accounts are picked.
Future<(List<LedgerEntry>, JournalBalances?)> _filtered(
  Ref ref, {
  required DateTime from,
  required DateTime to,
}) async {
  final filter = ref.watch(insightsFilterProvider);
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(from: from, to: to);
  if (filter.accountIds == null) return (entries, await readJournal(ref));
  return (filter.onPicked(entries), null);
}

/// The month the filter ends in (this month at the latest): its leakages, its change on the month
/// before, and the six-month spending trend, on the accounts picked.
/// Updates as the ledger changes, so a tab opened before the first messages
/// or statement were read fills once they are.
final insightsSummaryProvider = FutureProvider<InsightsSummary>((ref) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final last = ref.watch(insightsWindowProvider).now.end.addDays(-1);
  // A time that runs past today ends, for the trend, this month.
  final month = (last.isAfter(today) ? today : last).yearMonth;
  // A month before the trend's first month lets Fuliza repayments find their
  // draws.
  final (entries, journal) = await _filtered(
    ref,
    from: month.addMonths(-6).startInstant,
    to: month.endInstant,
  );
  return InsightsSummary.of(entries, month: month, journal: journal);
});

/// Tag names by id.
final tagNamesProvider = StreamProvider<Map<int, String>>(
  (ref) => ref
      .watch(tagsRepositoryProvider)
      .watchAll()
      .map((tags) => {for (final t in tags) t.id: t.name}),
);

/// Income, spending, leakages and Fuliza fees over the period the first scan
/// read, up to the end of today. Every message reads from the first
/// transaction found.
final firstInsightProvider = FutureProvider<FirstInsight>((ref) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final range = await ref.watch(scanRangeProvider.future);
  final to = today.addDays(1).startInstant;
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .categoryEntries(
        from: range.firstDay(today)?.startInstant ?? DateTime.utc(2000),
        to: to,
      );
  final from =
      range.firstDay(today)?.startInstant ??
      (entries.isEmpty ? today.startInstant : entries.first.occurredAt);
  return FirstInsight.of(
    entries,
    from: from,
    to: to,
    journal: await readJournal(ref),
  );
});

/// Spending (or money in) by category in the time filtered, and day by
/// day against the time before. Updates as the ledger changes.
final spendingChartProvider = FutureProvider<SpendingChart>((ref) async {
  ref.watch(ledgerChangesProvider);
  final filter = ref.watch(insightsFilterProvider);
  final window = ref.watch(insightsWindowProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  // A month before the previous window lets Fuliza repayments find draws.
  final (entries, journal) = await _filtered(
    ref,
    from: window.before.start.yearMonth.previous.startInstant,
    to: window.now.end.startInstant,
  );
  return SpendingChart.forWindow(
    entries,
    window: window.now,
    previous: window.before,
    today: today,
    moneyIn: filter.moneyIn,
    journal: journal,
  );
});

/// Category names by id.
final categoryNamesProvider = StreamProvider<Map<int, String>>(
  (ref) => ref
      .watch(categoriesRepositoryProvider)
      .watchAll()
      .map((all) => {for (final c in all) c.id: c.name}),
);

/// What changed in the time filtered against the same days of the time
/// before. Updates as the ledger changes.
final findingsProvider = FutureProvider<List<Finding>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final filter = ref.watch(insightsFilterProvider);
  final window = ref.watch(insightsWindowProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  // A month before the time before lets Fuliza repayments find their draws.
  final (entries, journal) = await _filtered(
    ref,
    from: window.before.start.yearMonth.previous.startInstant,
    to: today.isBefore(window.now.end)
        ? today.addDays(1).startInstant
        : window.now.end.startInstant,
  );
  return findingsFor(
    entries,
    today: today,
    journal: journal,
    window: window.now,
    previous: window.before,
    moneyIn: filter.moneyIn,
  );
});

/// Subcategories by their parent's id, in name order.
final subcategoriesProvider = StreamProvider<Map<int, List<Category>>>(
  (ref) => ref.watch(categoriesRepositoryProvider).watchAll().map((all) {
    final out = <int, List<Category>>{};
    for (final c in all) {
      if (c.parentId case final parent?) (out[parent] ??= []).add(c);
    }
    return out;
  }),
);

/// A top-level category's spending in [InsightsTime] (Insights' filter
/// passes its own), split by subcategory. Updates as the ledger changes.
final categoryBreakdownProvider =
    FutureProvider.family<CategoryBreakdown, (int, InsightsTime)>((
      ref,
      key,
    ) async {
      final (categoryId, time) = key;
      ref.watch(ledgerChangesProvider);
      final today = CalendarDate.local(ref.watch(clockProvider)());
      final window = time.window(
        today,
        weekStartsOn: ref.watch(weekStartsOnProvider),
      );
      final previous = time.previous(window);
      // A month before the previous window lets Fuliza repayments find
      // their draws.
      final entries = await ref
          .watch(transactionsRepositoryProvider)
          .categoryEntries(
            from: previous.start.yearMonth.previous.startInstant,
            to: window.end.startInstant,
          );
      return CategoryBreakdown.of(
        entries,
        categoryId: categoryId,
        window: window,
        previous: previous,
        journal: await readJournal(ref),
      );
    });

/// The accounts the account filter offers, by name: id and name.
final insightsAccountsProvider = StreamProvider<List<({int id, String name})>>(
  (ref) => ref
      .watch(accountsRepositoryProvider)
      .watchAll()
      .map(
        (list) => [
          for (final a in list)
            if (!a.hidden) (id: a.id, name: a.name),
        ],
      ),
);

/// The month looked back on, when the filter shows one calendar month;
/// null for any other time. Follows the accounts and money out or in.
final monthLookBackProvider = FutureProvider<MonthLookBack?>((ref) async {
  ref.watch(ledgerChangesProvider);
  final filter = ref.watch(insightsFilterProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final month = filter.time.shownMonth(today);
  if (month == null) return null;
  final (entries, journal) = await _filtered(
    ref,
    from: month.addMonths(-2).startInstant,
    to: month.endInstant,
  );
  return MonthLookBack.of(
    entries,
    month: month,
    today: today,
    moneyIn: filter.moneyIn,
    journal: journal,
  );
});
