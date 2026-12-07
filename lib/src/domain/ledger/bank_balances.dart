import '../enums.dart';
import 'balances.dart';
import 'ledger_entry.dart';

/// How long after a balance the person set, or confirmed, on a bank whose
/// messages carry none, the app asks again whether it is still right.
const stillRightAfter = Duration(days: 30);

/// [account]'s own entries from its opening date.
Iterable<LedgerEntry> _own(AccountOpening account, Iterable<LedgerEntry> all) =>
    all.where(
      (e) =>
          e.accountId == account.id &&
          e.currency == account.currency &&
          !e.occurredAt.isBefore(account.openingDate),
    );

/// Whether [account] is a bank with entries whose messages never carried a
/// balance, such as Co-op or KCB: only a balance the person set can say
/// what it holds.
bool reportsNoBalance(AccountOpening account, Iterable<LedgerEntry> all) {
  if (account.type != AccountType.bank) return false;
  var any = false;
  for (final e in _own(account, all)) {
    any = true;
    if (!e.isCorrection &&
        (e.balanceAfterMinor != null || e.claimedBalanceMinor != null)) {
      return false;
    }
  }
  return any;
}

/// Accounts whose opening can be unknown: banks and accounts of other
/// kinds. M-Pesa's messages carry its balance, cash starts from what the
/// person counts, and savings follow their own records.
const _mayBeUnknown = {AccountType.bank, AccountType.other};

/// Whether [account] has nothing to anchor its balance: its opening is
/// unknown ([AccountOpening.openingKnown]), and no message printed a
/// balance and the person set none since. What its entries add up to from
/// zero is no balance at all, so it shows as unknown and stays out of
/// totals, whether its first entry was money in or money out.
bool isUnanchored(AccountOpening account, Iterable<LedgerEntry> all) =>
    _mayBeUnknown.contains(account.type) &&
    !account.openingKnown &&
    !_own(account, all).any((e) => e.balanceAfterMinor != null);

/// Where checkpoint [e] came from: a balance the person set or confirmed,
/// one a message printed, or one a statement gave.
BalanceSource checkpointSource(LedgerEntry e) => e.isCorrection
    ? BalanceSource.userSet
    : switch (e.source) {
        TransactionSource.sms => BalanceSource.bankReported,
        TransactionSource.statement => BalanceSource.statementImported,
        TransactionSource.manual => BalanceSource.userSet,
      };

/// What anchors [account]'s balance now: its newest checkpoint's source,
/// else its opening's. Null for an account whose opening's source was not
/// kept and that has no checkpoint.
BalanceSource? anchorSource(AccountOpening account, Iterable<LedgerEntry> all) {
  LedgerEntry? last;
  for (final e in _own(account, all)) {
    if (e.balanceAfterMinor == null) continue;
    if (last == null || !e.occurredAt.isBefore(last.occurredAt)) last = e;
  }
  return last == null ? account.openingSource : checkpointSource(last);
}

/// How much is known of an account's balance.
enum BalanceState {
  /// Anchored, and nothing since says it may be off.
  known,

  /// Anchored, but some history is missing: messages from its senders
  /// that were not read since the anchor, or a balance that does not add
  /// up and is not resolved yet. Shown as "Some history missing".
  incomplete,

  /// Nothing anchors it ([isUnanchored]): "Unknown · Set it".
  unknown,
}

/// [account]'s [BalanceState]. [unresolvedGap] says its balance check has
/// a gap not yet resolved; [unreadSince] holds when messages from its
/// senders were received that are still not read, which count from a day
/// before its newest anchor.
BalanceState balanceState(
  AccountOpening account,
  Iterable<LedgerEntry> all, {
  bool unresolvedGap = false,
  Iterable<DateTime> unreadSince = const [],
}) {
  if (isUnanchored(account, all)) return BalanceState.unknown;
  if (unresolvedGap) return BalanceState.incomplete;
  DateTime anchor = account.openingDate;
  for (final e in _own(account, all)) {
    if (e.balanceAfterMinor != null && e.occurredAt.isAfter(anchor)) {
      anchor = e.occurredAt;
    }
  }
  final around = anchor.subtract(const Duration(days: 1));
  return unreadSince.any((at) => !at.isBefore(around))
      ? BalanceState.incomplete
      : BalanceState.known;
}

/// Whether to call [account] overdrawn at [heldMinor]: only when its
/// balance is below zero and known from the bank or the person, never from
/// an opening nobody knows, a statement alone, or a figure worked out from
/// zero. M-Pesa's Fuliza and cash below zero have their own words.
bool isOverdrawn(
  AccountOpening account,
  Iterable<LedgerEntry> all,
  int heldMinor,
) {
  if (heldMinor >= 0 || !_mayBeUnknown.contains(account.type)) return false;
  if (isUnanchored(account, all)) return false;
  final source = anchorSource(account, all);
  return source == BalanceSource.bankReported ||
      source == BalanceSource.userSet;
}

/// The newest balance the person set or confirmed on [account], if any.
LedgerEntry? lastSetBalance(AccountOpening account, Iterable<LedgerEntry> all) {
  LedgerEntry? last;
  for (final e in _own(account, all)) {
    if (!e.isCorrection || e.balanceAfterMinor == null) continue;
    if (last == null || !e.occurredAt.isBefore(last.occurredAt)) last = e;
  }
  return last;
}

/// Whether to ask "Still right?" about [account] at [now]: a bank whose
/// messages carry no balance, whose balance the person last set or
/// confirmed at least [stillRightAfter] ago.
bool stillRightDue(
  AccountOpening account,
  Iterable<LedgerEntry> all,
  DateTime now,
) {
  if (!reportsNoBalance(account, all)) return false;
  final last = lastSetBalance(account, all);
  return last != null && now.difference(last.occurredAt) >= stillRightAfter;
}

/// Money sent to [account] from another of the person's accounts whose
/// bank side has not been read yet: an M-Pesa payment to the bank's paybill
/// for this account's number ([LedgerEntry.transferAccountId]), not yet
/// paired. Each counts on the bank as money in, waiting for the bank's
/// message; once that message is read the two pair and the bank's own
/// entry counts instead. Only those after the account's newest balance
/// count: a balance stated after the money left already holds it.
List<LedgerEntry> waitingForBank(
  AccountOpening account,
  Iterable<LedgerEntry> all,
) {
  DateTime? since;
  for (final e in _own(account, all)) {
    if (e.balanceAfterMinor == null) continue;
    if (since == null || e.occurredAt.isAfter(since)) since = e.occurredAt;
  }
  return [
    for (final e in all)
      if (e.transferAccountId == account.id &&
          e.accountId != account.id &&
          e.isOutflow &&
          e.transferPairId == null &&
          e.currency == account.currency &&
          !e.occurredAt.isBefore(account.openingDate) &&
          (since == null || e.occurredAt.isAfter(since)))
        e,
  ];
}

/// What [waitingForBank] adds to [account].
int waitingForBankMinor(AccountOpening account, Iterable<LedgerEntry> all) =>
    waitingForBank(account, all).fold(0, (sum, e) => sum + e.amountMinor);

/// How far [e]'s available balance is from [runningMinor], the balance
/// the walk reached after it: positive when more is available than the
/// records say. Null when its message printed no available balance. Only
/// shown: holds and uncleared funds move an available balance, so it is
/// never a checkpoint nor a discrepancy.
int? availableGap(LedgerEntry e, int runningMinor) {
  final available = e.availableBalanceMinor;
  return available == null ? null : available - runningMinor;
}

/// The newest available balance [account]'s messages printed, while
/// nothing anchors it ([isUnanchored]): offered as what to set, never
/// counted until the person confirms it. Null when anchored, or when no
/// message printed one.
LedgerEntry? suggestedBalance(
  AccountOpening account,
  Iterable<LedgerEntry> all,
) {
  if (!isUnanchored(account, all)) return null;
  LedgerEntry? last;
  for (final e in _own(account, all)) {
    if (e.availableBalanceMinor == null) continue;
    if (last == null || !e.occurredAt.isBefore(last.occurredAt)) last = e;
  }
  return last;
}
