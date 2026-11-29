import '../books/journal_balances.dart';
import '../ledger/balances.dart';
import '../ledger/ledger_entry.dart';
import '../time/business_day.dart';
import '../time/calendar.dart';

/// What the drawer should hold at the end of a day: cash at the start, plus
/// cash in, less cash out.
class DayCash {
  const DayCash({
    required this.startMinor,
    required this.inMinor,
    required this.outMinor,
  });

  final int startMinor;
  final int inMinor;

  /// Including transaction costs.
  final int outMinor;

  int get expectedMinor => startMinor + inMinor - outMinor;
}

/// The drawer on [day], from the [cash] accounts' [entries] and the
/// journal's [balances], for a business whose day ends as [business] says.
DayCash dayCash(
  Iterable<AccountOpening> cash,
  Iterable<LedgerEntry> entries, {
  required JournalBalances balances,
  required CalendarDate day,
  BusinessDay business = BusinessDay.midnight,
}) {
  final accounts = cash.toList();
  final opened = {for (final a in accounts) a.id: a.openingDate};
  final list = entries.toList();
  final start = business.startOf(day);
  final end = business.endOf(day);
  var inMinor = 0;
  var outMinor = 0;
  for (final e in list) {
    final openedAt = opened[e.accountId];
    // Cash before an account's opening is held in its opening balance.
    if (openedAt == null ||
        e.occurredAt.isBefore(openedAt) ||
        e.occurredAt.isBefore(start) ||
        !e.occurredAt.isBefore(end)) {
      continue;
    }
    if (e.isInflow) {
      inMinor += e.amountMinor;
    } else {
      outMinor += e.amountMinor;
    }
    outMinor += e.feeMinor;
  }
  // A drawer whose records start this day holds its float from the start,
  // though the journal counts it only from its opening.
  final float = accounts
      .where(
        (a) => !a.openingDate.isBefore(start) && a.openingDate.isBefore(end),
      )
      .fold(0, (sum, a) => sum + a.openingBalanceMinor);
  return DayCash(
    startMinor:
        balances.totalWalletAt(accounts, at: start, where: (_) => true) + float,
    inMinor: inMinor,
    outMinor: outMinor,
  );
}

/// A closed day: what the drawer should have held and what was counted.
class DayClose {
  const DayClose({
    required this.day,
    required this.expectedMinor,
    required this.countedMinor,
    this.note,
  });

  final CalendarDate day;
  final int expectedMinor;
  final int countedMinor;
  final String? note;

  int get differenceMinor => countedMinor - expectedMinor;
}
