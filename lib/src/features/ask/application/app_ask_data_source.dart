import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/ask_queries.dart';
import '../../../data/repositories/ask_repository.dart';
import '../../../data/repositories/debts_repository.dart';
import '../../../data/repositories/fuliza_tracking.dart';
import '../../../data/repositories/goals_repository.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/stock_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/ask/data_source.dart';
import '../../../domain/ask/matcher.dart';
import '../../../domain/ask/periods.dart';
import '../../../domain/books/business_report.dart';
import '../../../domain/insights/leakage.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/time/calendar.dart';
import '../../balances/application/balances_providers.dart';
import '../../business_insights/application/business_report_providers.dart';
import '../../currency/application/currency_controller.dart';
import '../../home/application/safe_to_spend_provider.dart';
import '../../home/application/upcoming_bills_provider.dart';
import '../../lending/application/lending_providers.dart';
import '../../people/application/people_providers.dart';
import '../../spaces/application/spaces_providers.dart';
import '../../subscriptions/application/subscriptions_providers.dart';

/// [AskDataSource] on the open space's database. Every figure comes from
/// the same repositories and providers the app's screens use: safe to spend
/// from Home's provider, balances from the Balances screen's (the journal),
/// bills from Coming up, debts from the debt planner, profit from Business
/// insights.
class AppAskDataSource implements AskDataSource {
  AppAskDataSource(this._ref);

  final Ref _ref;

  AppDatabase get _db => _ref.read(appDatabaseProvider);

  CalendarDate get _today => CalendarDate.local(_ref.read(clockProvider)());

  @override
  Future<List<AskEntity>> entities() => askEntities(_db);

  @override
  Future<List<AskShortcut>> shortcuts() =>
      _ref.read(askRepositoryProvider).shortcuts();

  @override
  Future<List<LedgerEntry>> entries(DateTime from, DateTime to) => _ref
      .read(transactionsRepositoryProvider)
      .categoryEntries(from: from, to: to);

  @override
  Future<AskSafeToSpend?> safeToSpend() async {
    final safe = await _ref.read(safeToSpendTodayProvider.future);
    if (safe == null) return null;
    return AskSafeToSpend(
      leftTodayMinor: safe.leftTodayMinor,
      overMinor: safe.overTodayMinor,
    );
  }

  @override
  Future<List<AskLine>> billsDue() async => [
    for (final b in await _ref.read(upcomingBillsProvider.future))
      AskLine(b.name, b.amountMinor, date: b.dueDate),
  ];

  @override
  Future<List<AskLine>> subscriptions() async => [
    for (final l in (await _ref.read(
      subscriptionsOverviewProvider.future,
    )).lines)
      AskLine(l.subscription.name, l.monthlyCostMinor, date: l.nextDate),
  ];

  @override
  Future<List<AskLine>> debts() async => [
    for (final d
        in await _ref.read(debtsRepositoryProvider).debts(today: _today))
      if (d.balanceMinor > 0 && d.currency == BaseCurrency.code)
        AskLine(d.lender, d.balanceMinor),
  ];

  @override
  Future<List<AskLine>> lent() async {
    final today = _today;
    return [
      for (final loan in (await _ref.read(lendingOverviewProvider.future)).lent)
        if (loan.status(today) case final s
            when s.amountMinor - s.paidMinor > 0 &&
                loan.currency == BaseCurrency.code)
          AskLine(loan.person, s.amountMinor - s.paidMinor, date: loan.dueDate),
    ];
  }

  @override
  Future<List<AskLine>> owedToMe() async {
    if (!_sells) return const [];
    return [
      for (final c in await _ref.read(customersProvider.future))
        if (c.owedMinor > 0) AskLine(c.name, c.owedMinor, date: c.nextDue),
    ];
  }

  @override
  Future<List<AskLine>> goals() async => [
    for (final g in await _ref.read(goalsRepositoryProvider).goals())
      if (g.currency == BaseCurrency.code)
        AskLine(g.name, g.savedMinor, extraMinor: g.targetMinor),
  ];

  /// Each account as the Balances screen shows it, from the same provider:
  /// read from the journal, with Fuliza owed taken off M-Pesa. An account
  /// in another currency counts at its worth in the base.
  @override
  Future<List<AskLine>> balances() async => [
    for (final a in (await _ref.read(balancesOverviewProvider.future)).accounts)
      if (a.opening.currency == BaseCurrency.code)
        AskLine(
          a.account.name,
          a.heldMinor,
          savings: a.isSavings,
          fulizaOwedMinor: a.fulizaOwedMinor,
        )
      else if (a.inBaseMinor case final worth?)
        AskLine(a.account.name, worth, savings: a.isSavings),
  ];

  @override
  Future<AskLine> sales(AskPeriod period) => askSales(_db, period);

  @override
  Future<List<AskLine>> itemsSold(AskPeriod period) =>
      askItemsSold(_db, period);

  @override
  Future<int?> profit(AskPeriod period) async {
    if (!_sells) return null;
    final pnl = await _ref.read(
      businessProfitProvider(
        ReportPeriod(period.from, period.to, period.label(_today)),
      ).future,
    );
    return pnl.profitMinor;
  }

  @override
  Future<int> fees(AskPeriod period) async {
    // Two months before, so Fuliza repayments find their draws, as Insights.
    final history = await entries(
      period.fromInstant.subtract(const Duration(days: 62)),
      period.toInstant,
    );
    final leakage = LeakageBreakdown.of(
      history,
      from: period.fromInstant,
      to: period.toInstant,
      // readJournal, read once rather than watched.
      journal: await _ref
          .read(journalRepositoryProvider)
          .read(converter: _ref.read(currencyConverterProvider)),
    );
    return leakage.feesMinor + leakage.fulizaMinor;
  }

  @override
  Future<bool> fulizaShown() async => (await readFulizaTracking(_db)).shown;

  @override
  Future<List<AskLine>> lowStock() async => [
    for (final i in await _ref.read(stockRepositoryProvider).items())
      if (i.isLow) AskLine(i.name, 0, count: i.stockMilli),
  ];

  bool get _sells {
    final kind = _ref.read(activeSpaceProvider).kind;
    return kind == SpaceKind.business || kind == SpaceKind.farm;
  }
}
