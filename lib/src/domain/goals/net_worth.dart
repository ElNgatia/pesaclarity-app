import '../../core/money/money.dart';
import '../books/journal_balances.dart';
import '../enums.dart';
import '../ledger/balances.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';

/// What the user owns less what they owe, now and at the start of the month.
class NetWorth {
  const NetWorth({
    required this.assetsMinor,
    required this.debtsMinor,
    required this.startOfMonthMinor,
  });

  /// Net worth at [now] in [currency]: every account balance (Fuliza owed
  /// taken off) plus money lent
  /// and still owed back, less every debt.
  ///
  /// The start of the month uses balances just before the month began, the
  /// lent money then outstanding, and today's debts plus what was repaid on
  /// them since, less [debtsTakenThisMonthMinor], the borrowed money that
  /// came in since (see [borrowedInto]): a loan taken this month was not
  /// owed when the month began, so the money it brought is not a gain.
  factory NetWorth.at({
    required DateTime now,
    required Iterable<AccountOpening> accounts,
    required JournalBalances balances,
    required int debtsOwedMinor,
    required int debtsRepaidThisMonthMinor,
    required int debtsTakenThisMonthMinor,
    required int lentOutstandingMinor,
    required int lentOutstandingAtMonthStartMinor,
    String? currency,
  }) {
    currency ??= BaseCurrency.code;
    final monthStart = YearMonth.local(now).startInstant;
    bool inCurrency(AccountOpening a) => a.currency == currency;
    final balancesNow = balances.totalHeldAt(
      accounts,
      at: now,
      where: inCurrency,
    );
    final balancesThen = balances.totalHeldAt(
      accounts,
      at: monthStart,
      where: inCurrency,
    );
    return NetWorth(
      assetsMinor: balancesNow + lentOutstandingMinor,
      debtsMinor: debtsOwedMinor,
      startOfMonthMinor:
          balancesThen +
          lentOutstandingAtMonthStartMinor -
          (debtsOwedMinor +
              debtsRepaidThisMonthMinor -
              debtsTakenThisMonthMinor),
    );
  }

  final int assetsMinor;
  final int debtsMinor;
  final int startOfMonthMinor;

  int get valueMinor => assetsMinor - debtsMinor;

  /// Change since the month began; positive is better.
  int get changeThisMonthMinor => valueMinor - startOfMonthMinor;
}

/// Borrowed money that came into [accounts] in [entries], in [currency]: a
/// loan landing in an account, which is owed back and not earned. Fuliza
/// draws are left out, since Fuliza owed is taken off the M-Pesa balance
/// rather than counted with the debts. So is money from before an account's
/// opening balance, which holds it already.
int borrowedInto(
  Iterable<AccountOpening> accounts,
  Iterable<LedgerEntry> entries, {
  String? currency,
}) {
  currency ??= BaseCurrency.code;
  final opened = {
    for (final a in accounts)
      if (a.currency == currency) a.id: a.openingDate,
  };
  var total = 0;
  for (final e in entries) {
    final from = opened[e.accountId];
    if (from == null || e.occurredAt.isBefore(from) || !e.isInflow) continue;
    if (e.kind == TransactionKind.fulizaDraw) continue;
    if (roleOf(e) == LedgerRole.borrowing) total += e.amountMinor;
  }
  return total;
}
