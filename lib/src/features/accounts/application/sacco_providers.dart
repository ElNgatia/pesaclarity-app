import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/mappers/account_mappers.dart';
import '../../../data/repositories/debts_repository.dart';
import '../../../data/repositories/sacco_links.dart';
import '../../../data/repositories/sacco_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/accounts/own_and_owe.dart';
import '../../../domain/accounts/sacco.dart';
import '../../../domain/debts/debt.dart';
import '../../../domain/time/calendar.dart';
import '../../balances/application/balances_providers.dart';

/// What a SACCO's page shows.
class SaccoView {
  const SaccoView({
    required this.account,
    required this.details,
    required this.savedMinor,
    required this.recent,
    this.loan,
    this.paidThisMonth = false,
  });

  final AccountInfo account;
  final SaccoDetails details;

  /// Deposits and shares: the account's balance.
  final int savedMinor;
  final Debt? loan;
  final List<SaccoActivity> recent;

  /// Whether a deposit came in this month.
  final bool paidThisMonth;

  int get depositsMinor => savedMinor - details.sharesMinor;
}

final saccoViewProvider = FutureProvider.autoDispose.family<SaccoView?, int>((
  ref,
  accountId,
) async {
  ref.watch(ledgerChangesProvider);
  final repository = ref.watch(saccoRepositoryProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final db = ref.watch(appDatabaseProvider);
  await takeCheckOffs(db, today);
  final details = (await saccoDetailsOf(db, accountId))?.toDetails();
  final overview = await ref.watch(balancesOverviewProvider.future);
  final balance = overview.byId(accountId);
  if (details == null || balance == null) return null;
  final loan = details.loanDebtId == null
      ? null
      : (await ref.watch(debtsRepositoryProvider).debts(today: today))
            .where((d) => d.id == details.loanDebtId)
            .firstOrNull;
  final recent = await repository.recent(accountId);
  final month = today.yearMonth;
  return SaccoView(
    account: balance.account.toInfo(),
    details: details,
    savedMinor: balance.heldMinor,
    loan: loan,
    recent: recent,
    paidThisMonth: recent.any(
      (r) =>
          r.kind == SaccoActivityKind.deposit &&
          CalendarDate.local(r.at).yearMonth == month,
    ),
  );
});

/// Every SACCO with its details.
final saccosProvider = StreamProvider<List<(AccountInfo, SaccoDetails)>>(
  (ref) => ref
      .watch(saccoRepositoryProvider)
      .watchAll()
      .map(
        (all) => [
          for (final (account, details) in all)
            (account.toInfo(), details.toDetails()),
        ],
      ),
);

/// Each SACCO the person has not hidden, as "What you own and owe" counts
/// it: deposits and shares under Saved, its loan under Owed.
final saccoHoldingsProvider = Provider<List<SaccoHolding>>((ref) {
  final saccos = ref.watch(saccosProvider).value ?? const [];
  final overview = ref.watch(balancesOverviewProvider).value;
  final loans = ref.watch(saccoLoansProvider).value ?? const {};
  return [
    for (final (account, details) in saccos)
      if (!account.hidden)
        SaccoHolding(
          name: account.name,
          currency: account.currency,
          savedMinor: overview?.byId(account.id)?.heldMinor ?? 0,
          sharesMinor: details.sharesMinor,
          loanName: loans[details.loanDebtId]?.lender,
          loanOwedMinor: loans[details.loanDebtId]?.balanceMinor ?? 0,
        ),
  ];
});

/// The SACCOs' loans, by debt id.
final saccoLoansProvider = FutureProvider<Map<int, Debt>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final saccos = await ref.watch(saccosProvider.future);
  final ids = {for (final (_, d) in saccos) ?d.loanDebtId};
  if (ids.isEmpty) return const {};
  final today = CalendarDate.local(ref.watch(clockProvider)());
  return {
    for (final d
        in await ref.watch(debtsRepositoryProvider).debts(today: today))
      if (ids.contains(d.id)) d.id: d,
  };
});

/// Adds a SACCO: its account, details and any loan (see
/// [SaccoRepository.add]).
Future<int> addSacco(
  WidgetRef ref, {
  required String name,
  required String currency,
  required int depositsMinor,
  required int sharesMinor,
  required DateTime at,
  String? paybill,
  int? contributionMinor,
  int? borrowTimesTenths,
  SaccoLoanInput? loan,
}) => ref
    .read(saccoRepositoryProvider)
    .add(
      name: name,
      currency: currency,
      depositsMinor: depositsMinor,
      sharesMinor: sharesMinor,
      at: at,
      paybill: paybill,
      contributionMinor: contributionMinor,
      borrowTimesTenths: borrowTimesTenths,
      loan: loan,
    );
