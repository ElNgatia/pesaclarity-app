import '../books/journal_balances.dart';
import '../time/calendar.dart';
import 'balances.dart';
import 'bank_balances.dart';
import 'ledger_entry.dart';

/// Day-to-day money at the start of a day: each day-to-day account's real
/// worth (Fuliza owed taken off), less the rainy day fund and what is set
/// aside for goals. Savings accounts (SACCO, money market) are not counted.
class OnHand {
  const OnHand({
    required this.byAccount,
    required this.rainyDayMinor,
    required this.fulizaOwedMinor,
    this.goalsWantedMinor = 0,
    this.unknownAccountIds = const {},
  });

  /// What day-to-day [accounts] held at the start of [today], from the
  /// journal's [balances]. A balance set by hand today (in [entries])
  /// counts from the start of the day, so Home follows the figure the
  /// person just typed. A bank nothing anchors yet ([isUnanchored]) is
  /// left out: what its entries add up to from zero is no balance. Money
  /// waiting for a bank's message counts on the bank, as on Balances.
  /// [goalsKeptMinor] is what the goals kept aside
  /// hold (see `GoalsAside`).
  factory OnHand.at(
    Iterable<AccountOpening> accounts,
    Iterable<LedgerEntry> entries, {
    required JournalBalances balances,
    required CalendarDate today,
    required int rainyDayMinor,
    int goalsKeptMinor = 0,
  }) {
    final list = entries.toList();
    final start = today.startInstant;
    final byAccount = <int, int>{};
    var owed = 0;
    final unknown = <int>{};
    for (final account in accounts) {
      if (account.isSavings) continue;
      if (isUnanchored(account, list)) {
        unknown.add(account.id);
        continue;
      }
      final setToday = list
          .where(
            (e) =>
                e.accountId == account.id &&
                e.currency == account.currency &&
                e.isCorrection &&
                e.date == today,
          )
          .fold(0, (sum, e) => sum + e.signedMinor);
      // Money sent from M-Pesa that the bank's message has not shown yet
      // counts on the bank, as Balances counts it ([waitingForBank]).
      final waiting = waitingForBank(account, list)
          .where((e) => e.occurredAt.isBefore(start))
          .fold(0, (sum, e) => sum + e.amountMinor);
      byAccount[account.id] =
          balances.heldAt(account, at: start) + setToday + waiting;
      owed += balances.fulizaOwedAt(account, at: today.addDays(1).startInstant);
    }
    return OnHand(
      byAccount: byAccount,
      rainyDayMinor: rainyDayMinor,
      fulizaOwedMinor: owed,
      goalsWantedMinor: goalsKeptMinor,
      unknownAccountIds: unknown,
    );
  }

  /// Day-to-day accounts whose balance nobody knows (see
  /// [isUnanchored]); left out of [byAccount].
  final Set<int> unknownAccountIds;

  /// Whether every day-to-day account's balance is known. Without that,
  /// [totalMinor] is only part of the money and safe to spend is unknown.
  bool get known => unknownAccountIds.isEmpty;

  /// Each day-to-day account's worth, by account id.
  final Map<int, int> byAccount;

  /// Money in the rainy day fund: still in the accounts, not for spending.
  final int rainyDayMinor;

  /// Fuliza owed now, already taken off its account in [byAccount].
  final int fulizaOwedMinor;

  /// What the goals kept aside hold while nothing has dipped into them.
  final int goalsWantedMinor;

  int get accountsMinor => byAccount.values.fold(0, (sum, v) => sum + v);

  /// The accounts less the rainy day fund, before goals are set aside.
  int get beforeGoalsMinor => accountsMinor - rainyDayMinor;

  /// What is set aside for goals: all they hold, or, once spending has
  /// gone past the free money, as much as is left. Never below zero.
  int get goalsAsideMinor {
    final before = beforeGoalsMinor;
    if (before <= 0 || goalsWantedMinor <= 0) return 0;
    return before < goalsWantedMinor ? before : goalsWantedMinor;
  }

  /// How much spending has dipped into the goals kept aside.
  int get goalsDippedMinor => goalsWantedMinor - goalsAsideMinor;

  /// On hand: the accounts less the rainy day fund and what is set aside
  /// for goals. Zero, not below, when spending has only dipped into the
  /// goals; below zero when Fuliza or an overdraft is more than the money.
  int get totalMinor => beforeGoalsMinor - goalsAsideMinor;
}
