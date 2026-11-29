import '../../core/money/money.dart';
import '../books/journal_balances.dart';
import 'fuliza.dart';
import 'ledger_entry.dart';
import 'ledger_role.dart';

/// Honest totals for a period: own transfers, borrowing and money awaiting a
/// payee name never count as income or spending.
class LedgerTotals {
  const LedgerTotals({
    this.incomeMinor = 0,
    this.spendingMinor = 0,
    this.feesMinor = 0,
    this.taxMinor = 0,
    this.savingMinor = 0,
    this.debtRepaymentMinor = 0,
    this.borrowingMinor = 0,
    this.ownTransferMinor = 0,
    this.awaitingPayeeMinor = 0,
    this.moneyInMinor = 0,
  });

  /// Totals for entries in [currency] whose time is in `[from, to)`.
  ///
  /// [history] should reach back before [from] so Fuliza repayments can be
  /// matched to earlier draws. Fees include charges, the transaction cost on
  /// every entry (own transfers too, since moving money still costs), what
  /// an own transfer across currencies cost to exchange (on the day the
  /// money arrived; a gain lowers fees) and the fee share of Fuliza
  /// repayments; the rest of a repayment counts as debt repayment. Own
  /// transfers are counted once, by their outflow half; one that moved
  /// money into savings (see [isSavedByTransfer]) counts as saving instead.
  ///
  /// With the space's [journal] (decision 0018, stage 4), what each entry
  /// earned, spent, paid in fees and tax and saved is read from the
  /// postings of its journal entry ([JournalBalances.partsOf]), so these
  /// totals are the journal's: Fuliza charged once, when it charges, as
  /// the balances show it; what a transfer lost on the way as its fee; a
  /// customer paying what they owe as money owed coming in rather than
  /// income again. Which entries count, and money in, own transfers,
  /// borrowing, what came off a debt and money awaiting a name, still
  /// follow [history]; an entry the journal has not posted counts as it
  /// reads alone.
  factory LedgerTotals.of(
    Iterable<LedgerEntry> history, {
    required DateTime from,
    required DateTime to,
    String? currency,
    JournalBalances? journal,
  }) {
    currency ??= BaseCurrency.code;
    final all = history.where((e) => e.currency == currency).toList();
    final fuliza = FulizaLedger.of(all);

    var income = 0;
    var spending = 0;
    var fees = 0;
    var tax = 0;
    var saving = 0;
    var repayment = 0;
    var borrowing = 0;
    var transfers = 0;
    var awaiting = 0;
    var arrived = 0;
    for (final entry in all) {
      if (entry.occurredAt.isBefore(from) || !entry.occurredAt.isBefore(to)) {
        continue;
      }
      final amount = entry.amountMinor;
      if (isMoneyArrived(entry)) arrived += amount;
      final role = roleOf(entry);
      if (journal?.partsOf(entry) case final posted?) {
        income += posted.incomeMinor;
        spending += posted.spendingMinor;
        // What an exchange cost posts in its own entry, on the day the
        // money arrived, as the entry carries it.
        fees += posted.allFeesMinor + (entry.exchangeCostMinor ?? 0);
        tax += posted.taxMinor;
        saving += posted.savingMinor;
        switch (role) {
          // What came off what was borrowed: the journal counts Fuliza's
          // charges when they are charged, so they stay out.
          case LedgerRole.debtRepayment:
            repayment += fuliza.principalOf(entry);
          case LedgerRole.borrowing:
            borrowing += amount;
          case LedgerRole.ownTransfer when isSavedByTransfer(entry):
            saving += amount;
          case LedgerRole.ownTransfer when entry.isOutflow:
            transfers += amount;
          case LedgerRole.awaitingPayee:
            awaiting += amount;
          case _:
            break;
        }
        continue;
      }
      fees += feeOf(entry) + (entry.exchangeCostMinor ?? 0);
      switch (role) {
        case LedgerRole.income:
          income += amount;
        case LedgerRole.spending:
          spending += amount;
        case LedgerRole.fee:
          fees += amount;
        case LedgerRole.tax:
          tax += amount;
        case LedgerRole.saving:
          saving += amount;
        case LedgerRole.debtRepayment:
          fees += fuliza.feeOf(entry);
          repayment += fuliza.principalOf(entry);
        case LedgerRole.borrowing:
          borrowing += amount;
        case LedgerRole.ownTransfer:
          if (isSavedByTransfer(entry)) {
            saving += amount;
          } else if (entry.isOutflow) {
            transfers += amount;
          }
        case LedgerRole.awaitingPayee:
          awaiting += amount;
        case LedgerRole.correction ||
            LedgerRole.betweenSpaces ||
            LedgerRole.lending ||
            LedgerRole.leftOut:
          break;
        case LedgerRole.reversal:
          if (entry.isInflow) {
            spending -= amount;
          } else {
            income -= amount;
          }
      }
    }
    return LedgerTotals(
      incomeMinor: income,
      spendingMinor: spending,
      feesMinor: fees,
      taxMinor: tax,
      savingMinor: saving,
      debtRepaymentMinor: repayment,
      borrowingMinor: borrowing,
      ownTransferMinor: transfers,
      awaitingPayeeMinor: awaiting,
      moneyInMinor: arrived,
    );
  }

  final int incomeMinor;

  /// Spending net of refunds. Excludes fees, tax, savings and debt payments.
  final int spendingMinor;
  final int feesMinor;
  final int taxMinor;

  /// Money put into savings: paid to a savings payee, or moved into one of
  /// the person's own savings accounts.
  final int savingMinor;

  /// Debt repayments excluding the Fuliza fee share.
  final int debtRepaymentMinor;
  final int borrowingMinor;

  /// Moves between the person's own accounts, other than into savings.
  final int ownTransferMinor;

  /// Received from people not yet named; neutral until they are.
  final int awaitingPayeeMinor;

  /// Money in: all the money that arrived ([isMoneyArrived]), income and
  /// money from people not named yet. What every "money in" figure shows
  /// (Home, Activity, Insights, week by week, Ask); [incomeMinor] stays the
  /// income that ratios, tax and profit use.
  final int moneyInMinor;
}
