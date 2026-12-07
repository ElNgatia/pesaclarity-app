import '../../core/money/money.dart';
import '../enums.dart';
import 'fuliza_debt.dart';
import 'fuliza_terms.dart';
import 'ledger_entry.dart';

/// Accounts that hold savings rather than day-to-day money.
const savingsAccountTypes = {AccountType.sacco, AccountType.moneyMarket};

/// What the ledger needs to know to work out an account's balance.
class AccountOpening {
  AccountOpening({
    required this.id,
    required this.type,
    required this.openingBalanceMinor,
    required this.openingDate,
    String? currency,
    this.countsOnHand,
    this.openingSource,
  }) : currency = currency ?? BaseCurrency.code;

  final int id;
  final AccountType type;

  /// What it held at [openingDate]; 0 when nobody knows (see
  /// [openingKnown]).
  final int openingBalanceMinor;

  /// Where [openingBalanceMinor] came from, when that was kept.
  final BalanceSource? openingSource;

  /// Whether anyone knows what it opened with: false for a bank whose
  /// messages carry no balance and whose opening nobody set.
  bool get openingKnown => openingSource != BalanceSource.unknown;

  /// The instant [openingBalanceMinor] was true; earlier entries are ignored.
  final DateTime openingDate;
  final String currency;

  /// Whether it counts in On hand and Safe to spend, as the person set it
  /// on the account; null follows its type.
  final bool? countsOnHand;

  /// Whether it is kept apart from day-to-day money: a savings account
  /// (SACCO, money market), unless the person counts it in On hand, or any
  /// account they took out of On hand.
  bool get isSavings => !(countsOnHand ?? !savingsAccountTypes.contains(type));

  /// Whether the account can owe Fuliza: M-Pesa.
  bool get canOweFuliza => type == AccountType.mpesa;
}

/// [account]'s own entries from its opening date, oldest first.
List<LedgerEntry> _ownEntries(
  AccountOpening account,
  Iterable<LedgerEntry> entries,
) => [
  for (final entry in entries)
    if (entry.accountId == account.id &&
        entry.currency == account.currency &&
        !entry.occurredAt.isBefore(account.openingDate))
      entry,
]..sort(_chronological);

/// How far a claimed balance may be from what the entries add up to and
/// still be used: one unit of the currency.
int claimToleranceMinor(String currency) {
  var minor = 1;
  for (var i = 0; i < minorUnitDigits(currency); i++) {
    minor *= 10;
  }
  return minor;
}

/// The wallet balance a trusted checkpoint states. A correction on an
/// account that can owe Fuliza holds what the person said the account is
/// worth: below zero, the wallet is empty and the rest is Fuliza owed.
int checkpointWallet(AccountOpening account, LedgerEntry checkpoint) {
  final stated = checkpoint.balanceAfterMinor!;
  if (checkpoint.isCorrection && account.canOweFuliza && stated < 0) return 0;
  return stated;
}

/// Whether the person confirmed [e]'s balance with a correction at the same
/// instant, just after it, among its account's entries [own]: "It's just a
/// correction" for a gap between two balances printed in the same minute,
/// which leave no time between them for the correction. The gap at [e] is
/// then their own figure: the balance check finds none, and the journal
/// posts it to Balance corrections.
bool confirmedByCorrection(
  LedgerEntry e,
  Iterable<LedgerEntry> own,
  AccountOpening account,
) =>
    !e.isCorrection &&
    e.balanceAfterMinor != null &&
    own.any(
      (c) =>
          c.isCorrection &&
          c.balanceAfterMinor != null &&
          c.occurredAt.isAtSameMomentAs(e.occurredAt) &&
          c.order > e.order &&
          checkpointWallet(account, c) == checkpointWallet(account, e),
    );

/// One account's entries as balances read them: what each changes the
/// wallet by, the wallet balance at each checkpoint and, for M-Pesa, the
/// Fuliza debt.
class WalletWalk {
  WalletWalk._(
    this.account,
    this.entries,
    this._funded,
    this._fundedBy,
    this._adjust,
    this.checkpoints,
    this._repaidBy,
  );

  /// Walks [account]'s entries in [all].
  ///
  /// A balance a parser rule or statement reported, or one the person set,
  /// is a checkpoint. A balance the reader found or the person typed while
  /// checking a message is only a claim: it becomes a checkpoint when it is
  /// within [claimToleranceMinor] of the last checkpoint (or the opening
  /// balance) plus the entries since, and is otherwise left out.
  ///
  /// On M-Pesa the walk also keeps the Fuliza debt ([fuliza]), and reads
  /// what M-Pesa's balances show Fuliza did:
  ///
  /// * Money in while Fuliza is owed, whose balance is lower than the
  ///   wallet plus the amount: M-Pesa kept the difference to repay Fuliza
  ///   (up to what is owed, plus daily charges when the wallet is left with
  ///   money). Its repayment message, when read too, is the same event.
  /// * A payment that leaves the wallet at 0 though it took more than the
  ///   wallet held, with no Fuliza draw message: Fuliza covered the rest,
  ///   plus its access fee ([FulizaTerms.accessFee]).
  /// * Any reported balance above 0: M-Pesa only credits the wallet once
  ///   Fuliza is clear, so nothing is owed after it.
  factory WalletWalk.of(AccountOpening account, Iterable<LedgerEntry> all) {
    final own = _ownEntries(account, all);
    final fuliza = account.canOweFuliza;
    final funded = <int>{};
    final fundedBy = <int, int>{};
    LedgerEntry? lastReported;
    for (final e in own) {
      if (e.kind == TransactionKind.fulizaDraw &&
          lastReported != null &&
          e.occurredAt.difference(lastReported.occurredAt) <=
              fulizaTerms.fundedWithin) {
        funded.add(e.id);
        fundedBy.update(
          lastReported.id,
          (sum) => sum + e.signedMinor,
          ifAbsent: () => e.signedMinor,
        );
      }
      if (e.balanceAfterMinor != null || e.claimedBalanceMinor != null) {
        lastReported = e;
      }
    }

    // A repayment message prints the balance after the money it was taken
    // from, so both messages show the same balance: one event.
    final repaidBy = <int, LedgerEntry>{};
    final repaying = <int, LedgerEntry>{};
    if (fuliza) {
      for (final r in own) {
        if (r.kind != TransactionKind.fulizaRepayment) continue;
        final balance = r.balanceAfterMinor ?? r.claimedBalanceMinor;
        if (balance == null) continue;
        LedgerEntry? best;
        for (final i in own) {
          if (!_mayRepayFuliza(i) ||
              i.balanceAfterMinor != balance ||
              repaidBy.containsKey(i.id)) {
            continue;
          }
          final apart = i.occurredAt.difference(r.occurredAt).abs();
          if (apart > fulizaTerms.repaidWithin) continue;
          if (best == null ||
              apart < best.occurredAt.difference(r.occurredAt).abs()) {
            best = i;
          }
        }
        if (best != null) {
          repaidBy[best.id] = r;
          repaying[r.id] = best;
        }
      }
    }

    final adjust = <int, int>{};
    final walk = WalletWalk._(
      account,
      own,
      funded,
      fundedBy,
      adjust,
      {},
      repaidBy,
    );
    final tolerance = claimToleranceMinor(account.currency);
    final book = FulizaBook();
    final done = <int>{};
    LedgerEntry? lastRepayment;
    // Whether the wallet is known yet: a reported balance came before.
    var known = false;
    var running = account.openingBalanceMinor;
    for (final e in own) {
      var reported = e.balanceAfterMinor;
      if (fuliza) {
        if (e.kind == TransactionKind.fulizaDraw) {
          // A draw whose message came just after a repayment that already
          // covered its total was cleared by that repayment.
          final r = lastRepayment;
          final total = e.owedAfterMinor;
          final alreadyRepaid =
              r != null &&
              total != null &&
              !funded.contains(e.id) &&
              e.occurredAt.difference(r.occurredAt) <=
                  fulizaTerms.repaidWithin &&
              total <= r.amountMinor + tolerance;
          if (!alreadyRepaid) book.draw(e);
        } else if (e.kind == TransactionKind.fulizaRepayment) {
          lastRepayment = e;
          final inflow = repaying[e.id];
          if (inflow == null) {
            book.repay(e.amountMinor, e.date);
            book.stated(e);
          } else {
            // Counted with the money it came from.
            adjust[e.id] = e.amountMinor;
            // Before that money, its balance is not yet true.
            if (!done.contains(inflow.id)) reported = null;
          }
        }
      }
      var delta = walk._base(e) + walk.fundedBy(e) + (adjust[e.id] ?? 0);
      if (fuliza && !e.isCorrection && e.balanceAfterMinor != null) {
        final balance = e.balanceAfterMinor!;
        final expected = running + delta;
        if (_mayRepayFuliza(e)) {
          final r = repaidBy[e.id];
          if (r != null) {
            book.repay(r.amountMinor, r.date);
            book.stated(r);
            lastRepayment = r;
            adjust[e.id] = -r.amountMinor;
            delta -= r.amountMinor;
          } else if (book.owedMinor > 0 && expected - balance > 0) {
            final owed = book.owedMinor;
            final allowance = balance > 0 ? book.chargeAllowance(e.date) : 0;
            final short = expected - balance;
            final paid = short < owed + allowance ? short : owed + allowance;
            final charges = paid > owed ? paid - owed : 0;
            book.repaidFrom(e, paid, charges);
            adjust[e.id] = -paid;
            delta -= paid;
          }
        } else if (e.isOutflow &&
            known &&
            balance == 0 &&
            expected < 0 &&
            walk.fundedBy(e) == 0 &&
            !_drawFollows(e, own) &&
            e.kind != TransactionKind.fulizaRepayment) {
          book.drawnFor(e, -expected);
          adjust[e.id] = -expected;
          delta -= expected;
        }
        done.add(e.id);
      }
      running += delta;
      if (reported != null) {
        running = checkpointWallet(account, e);
        walk.checkpoints[e.id] = running;
        known = true;
        if (fuliza) {
          if (e.isCorrection) {
            book.correction(e);
          } else if (running > 0 &&
              e.kind != TransactionKind.fulizaDraw &&
              !_repaymentFollows(e, own, repaying)) {
            book.walletHasMoney(e);
          }
        }
      } else if (e.claimedBalanceMinor case final claimed?
          when e.balanceAfterMinor == null &&
              (claimed - running).abs() <= tolerance) {
        running = claimed;
        walk.checkpoints[e.id] = claimed;
        known = true;
      }
      walk._owedAfter[e.id] = book.owedMinor;
    }
    walk.fuliza = book.result();
    return walk;
  }

  final AccountOpening account;

  /// The account's own entries from its opening date, oldest first.
  final List<LedgerEntry> entries;
  final Set<int> _funded;
  final Map<int, int> _fundedBy;

  /// What Fuliza changed an entry's effect on the wallet by.
  final Map<int, int> _adjust;

  /// Fuliza drawn to fund the payment that reported balance [e]: in that
  /// balance already, though its message came just after.
  int fundedBy(LedgerEntry e) => _fundedBy[e.id] ?? 0;

  /// The wallet balance after each checkpoint, by entry id.
  final Map<int, int> checkpoints;

  /// Fuliza repayment messages counted with the money in they came from,
  /// by the money in's id.
  final Map<int, LedgerEntry> _repaidBy;

  final _owedAfter = <int, int>{};

  /// Whether Fuliza draw [e] funded the payment just before it, so it adds
  /// nothing to the wallet itself (see [fundedBy]).
  bool isFunded(LedgerEntry e) => _funded.contains(e.id);

  /// The Fuliza repayment message counted with money in [e], if any.
  LedgerEntry? repaidWith(LedgerEntry e) => _repaidBy[e.id];

  /// Fuliza owed once [e] is counted: zero for accounts that cannot owe
  /// Fuliza, and for entries the walk did not count.
  int owedAfter(LedgerEntry e) => _owedAfter[e.id] ?? 0;

  /// Fuliza owed just before [e] is counted: what the entry before it left
  /// owed, or nothing for the first.
  int owedBefore(LedgerEntry e) {
    final i = entries.indexWhere((x) => x.id == e.id);
    return i > 0 ? owedAfter(entries[i - 1]) : 0;
  }

  /// The Fuliza debt after the entries; nothing for other accounts.
  late final FulizaDebt fuliza;

  int _base(LedgerEntry e) {
    if (e.kind == TransactionKind.fulizaDraw) {
      return _funded.contains(e.id) ? 0 : e.signedMinor;
    }
    return e.signedMinor - e.feeMinor;
  }

  /// What [e] changes the wallet by. A Fuliza draw adds its amount, but its
  /// access fee is owed to Fuliza; a draw just after a reported balance
  /// funded the payment that reported it, so it adds nothing. Money in that
  /// M-Pesa kept for Fuliza adds only what reached the wallet, and a payment
  /// Fuliza covered takes only what the wallet held.
  int change(LedgerEntry e) => _base(e) + (_adjust[e.id] ?? 0);

  bool isCheckpoint(LedgerEntry e) => checkpoints.containsKey(e.id);
}

/// Money in that M-Pesa would use to repay Fuliza first.
bool _mayRepayFuliza(LedgerEntry e) =>
    e.isInflow &&
    !e.isCorrection &&
    e.kind != TransactionKind.fulizaDraw &&
    e.kind != TransactionKind.fulizaRepayment;

/// Whether a repayment message of its own comes just after [e], as on a
/// statement, where the money in shows the balance before the repayment.
bool _repaymentFollows(
  LedgerEntry e,
  List<LedgerEntry> own,
  Map<int, LedgerEntry> repaying,
) => own.any(
  (r) =>
      r.kind == TransactionKind.fulizaRepayment &&
      !repaying.containsKey(r.id) &&
      _chronological(r, e) > 0 &&
      r.occurredAt.difference(e.occurredAt) <= fulizaTerms.repaidWithin,
);

/// Whether a Fuliza draw message came just after [e], funding it.
bool _drawFollows(LedgerEntry e, List<LedgerEntry> own) => own.any(
  (d) =>
      d.kind == TransactionKind.fulizaDraw &&
      !d.occurredAt.isBefore(e.occurredAt) &&
      d.occurredAt.difference(e.occurredAt) <= fulizaTerms.fundedWithin,
);

int _chronological(LedgerEntry a, LedgerEntry b) {
  final byTime = a.occurredAt.compareTo(b.occurredAt);
  return byTime != 0 ? byTime : a.order.compareTo(b.order);
}
