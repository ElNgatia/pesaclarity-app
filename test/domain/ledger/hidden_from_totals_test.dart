import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/books/books.dart';
import 'package:pesaclarity/src/domain/books/journal_balances.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/activity_feed.dart';
import 'package:pesaclarity/src/domain/ledger/activity_lines.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_role.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/domain/ledger/row_origin.dart';

import '../fixtures.dart';

// Decision 0036: a row hidden from totals moves its account and counts in
// no total, its fee neither.

void main() {
  LedgerEntry cafe({bool hidden = true, int fee = 0, int? pair}) => LedgerEntry(
    id: 1,
    accountId: 1,
    occurredAt: eat(2026, 11, 18, 20),
    amountMinor: kes(3200),
    direction: TransactionDirection.outflow,
    kind: TransactionKind.till,
    feeMinor: kes(fee),
    categoryId: 7,
    categoryType: CategoryType.expense,
    transferPairId: pair,
    hiddenFromTotals: hidden,
  );

  LedgerEntry refund({bool hidden = true}) => LedgerEntry(
    id: 2,
    accountId: 1,
    occurredAt: eat(2026, 11, 19, 9),
    amountMinor: kes(3200),
    direction: TransactionDirection.inflow,
    kind: TransactionKind.received,
    payeeId: 4,
    hiddenFromTotals: hidden,
  );

  test('one role for it, which every total reads', () {
    expect(roleOf(cafe()), LedgerRole.leftOut);
    expect(neutralRoles, contains(LedgerRole.leftOut));
    expect(spendingOf(cafe()), 0);
    expect(incomeOf(refund()), 0);
    expect(isMoneyArrived(refund()), isFalse);
    expect(feeOf(cafe(fee: 13)), 0);
    expect(countsInTotals(cafe()), isFalse);
    expect(feeOf(cafe(hidden: false, fee: 13)), kes(13));
    expect(spendingOf(cafe(hidden: false)), kes(3200));
  });

  test('an own transfer or a loan wins over hiding, as they always do', () {
    expect(roleOf(cafe(pair: 9)), LedgerRole.ownTransfer);
  });

  test("totals leave it out, its fee too; it is still Activity's", () {
    final totals = LedgerTotals.of(
      [cafe(fee: 13), refund(), cafe(hidden: false).copyWith(accountId: 2)],
      from: eat(2026, 11, 16, 0),
      to: eat(2026, 11, 23, 0),
    );
    expect(totals.spendingMinor, kes(3200));
    expect(totals.feesMinor, 0);
    expect(totals.moneyInMinor, 0);
    expect(totals.incomeMinor, 0);

    expect(ActivityType.hidden.matches(cafe()), isTrue);
    expect(ActivityType.hidden.matches(cafe(hidden: false)), isFalse);
    expect(ActivityType.all.matches(cafe()), isTrue);
    expect(ActivityType.spending.matches(cafe()), isFalse);
    expect(ActivityType.fees.matches(cafe(fee: 13)), isFalse);
    expect(ActivityType.moneyIn.matches(refund()), isFalse);
  });

  test('the journal posts it against Left out of totals, fee and all, so '
      'its account moves and nothing counts', () {
    final entry = postEntry(cafe(fee: 13), categories: const {});
    final sums = <BookAccount, int>{};
    for (final l in entry.lines) {
      sums[l.account] = (sums[l.account] ?? 0) + l.amountMinor;
    }
    expect(sums, {
      BookAccount.leftOutOfTotals: kes(3213),
      const BookAccount.money(1): -kes(3213),
    });
    expect(entry.lines.fold(0, (s, l) => s + l.amountMinor), 0);
    final parts = PostedParts.of(sums);
    expect(
      [
        parts.spendingMinor,
        parts.incomeMinor,
        parts.feesMinor,
        parts.taxMinor,
        parts.savingMinor,
      ],
      [0, 0, 0, 0, 0],
    );
    expect(BookAccount.leftOutOfTotals.accountClass, BookAccountClass.equity);
    expect(BookAccount.parse('leftOutOfTotals'), BookAccount.leftOutOfTotals);
  });

  test('it shows on its own line, never folded into a day of airtime', () {
    LedgerEntry airtime(int id, {bool hidden = false}) => LedgerEntry(
      id: id,
      accountId: 1,
      occurredAt: eat(2026, 11, 18, 8 + id),
      amountMinor: kes(100),
      direction: TransactionDirection.outflow,
      kind: TransactionKind.airtime,
      hiddenFromTotals: hidden,
    );
    final lines = collapseNoise([
      airtime(1),
      airtime(2),
      airtime(3, hidden: true),
    ]);
    expect(lines.whereType<DailyNoiseLine>().single.count, 2);
    expect(lines.whereType<EntryLine>().single.entry.id, 3);
  });

  test('only a read row that counts in totals, and is linked to nothing, '
      'can be hidden', () {
    for (final role in [
      LedgerRole.spending,
      LedgerRole.income,
      LedgerRole.fee,
      LedgerRole.awaitingPayee,
      LedgerRole.reversal,
    ]) {
      expect(canHideFromTotals(RowOrigin.message, role, linked: false), isTrue);
      expect(
        canHideFromTotals(RowOrigin.statement, role, linked: false),
        isTrue,
      );
      expect(canHideFromTotals(RowOrigin.message, role, linked: true), isFalse);
      expect(canHideFromTotals(RowOrigin.byHand, role, linked: false), isFalse);
    }
    for (final role in [
      LedgerRole.ownTransfer,
      LedgerRole.borrowing,
      LedgerRole.debtRepayment,
      LedgerRole.lending,
      LedgerRole.correction,
      LedgerRole.betweenSpaces,
    ]) {
      expect(
        canHideFromTotals(RowOrigin.message, role, linked: false),
        isFalse,
      );
    }
  });
}
