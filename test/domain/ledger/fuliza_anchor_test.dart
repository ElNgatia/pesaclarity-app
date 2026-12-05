// M-Pesa's own messages are the truth for its balance: each "New M-PESA
// balance" is an anchor the app's balance must equal, whatever Fuliza did,
// in whatever order the messages came, and whatever the person marks or
// recategorises. Fuliza owed is a debt of its own. Synthetic messages only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/books/books.dart';
import 'package:pesaclarity/src/domain/books/journal.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/domain/ledger/balances.dart';
import 'package:pesaclarity/src/domain/ledger/fuliza_debt.dart';
import 'package:pesaclarity/src/domain/ledger/gap_leads.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';

import '../../helpers/journal_reads.dart';
import '../fixtures.dart';

final mp = AccountOpening(
  id: 1,
  type: AccountType.mpesa,
  openingBalanceMinor: 0,
  openingDate: eat(2026, 11, 1, 0),
);

/// One M-Pesa message as the app stores it.
LedgerEntry msg(
  int id,
  DateTime at,
  int amount, {
  bool into = false,
  TransactionKind kind = TransactionKind.till,
  int? balance,
  int fee = 0,
  int? owed,
  int? categoryId,
  int? payeeId,
  int? transferAccountId,
  bool hidden = false,
  TransactionSource source = TransactionSource.sms,
  String? note,
}) => LedgerEntry(
  id: id,
  accountId: mp.id,
  occurredAt: at,
  amountMinor: amount,
  direction: into ? TransactionDirection.inflow : TransactionDirection.outflow,
  kind: kind,
  feeMinor: fee,
  balanceAfterMinor: balance,
  owedAfterMinor: owed,
  categoryId: categoryId,
  payeeId: payeeId,
  transferAccountId: transferAccountId,
  hiddenFromTotals: hidden,
  source: source,
  note: note,
);

DateTime secondsAfter(DateTime t, int s) => t.add(Duration(seconds: s));

/// Just after [e]: what the app shows once [e] is in.
DateTime after(LedgerEntry e) => secondsAfter(e.occurredAt, 1);

/// Every message with a stated balance leaves the app's M-Pesa balance at
/// exactly that figure, never below zero.
///
/// A repayment message read before the money it was taken from prints the
/// balance after both; its anchor holds once that money is in ([early]).
void expectAnchored(List<LedgerEntry> all, {Set<int> early = const {}}) {
  for (final e in all) {
    final stated = e.balanceAfterMinor;
    if (stated == null || e.isCorrection || early.contains(e.id)) continue;
    expect(
      balanceAt(mp, all, at: after(e)),
      stated,
      reason: 'after ${e.id} (${e.kind.name})',
    );
  }
  for (final e in all) {
    expect(balanceAt(mp, all, at: after(e)), greaterThanOrEqualTo(0));
  }
}

final t0 = eat(2026, 11, 2, 9);
final pay = eat(2026, 11, 3, 18, 40);
final paid = eat(2026, 11, 5, 9);

/// 500 in; a payment of 800 that M-Pesa leaves at 0; Fuliza lent 300 for
/// it with an access fee of 3, so 303 is owed.
List<LedgerEntry> drawn() => [
  msg(
    1,
    t0,
    kes(500),
    into: true,
    kind: TransactionKind.received,
    balance: kes(500),
  ),
  msg(2, pay, kes(800), kind: TransactionKind.paybill, balance: 0),
  msg(
    3,
    secondsAfter(pay, 20),
    kes(300),
    into: true,
    kind: TransactionKind.fulizaDraw,
    fee: kes(3),
    owed: kes(303),
  ),
];

void main() {
  group('the balance is what M-Pesa says', () {
    test('a Fuliza draw on a payment: the wallet stays at 0, 303 owed', () {
      final all = drawn();
      expectAnchored(all);
      expect(balanceAt(mp, all, at: after(all.last)), 0);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), kes(303));
    });

    test('money in while Fuliza is owed repays it first', () {
      final all = [
        ...drawn(),
        msg(
          4,
          paid,
          kes(1000),
          into: true,
          kind: TransactionKind.received,
          balance: kes(697),
        ),
        msg(
          5,
          secondsAfter(paid, 5),
          kes(303),
          kind: TransactionKind.fulizaRepayment,
          balance: kes(697),
        ),
      ];
      expectAnchored(all);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });

    test('a partial repayment, then the rest', () {
      final all = [
        ...drawn(),
        msg(
          4,
          paid,
          kes(100),
          into: true,
          kind: TransactionKind.received,
          balance: 0,
        ),
        msg(
          5,
          secondsAfter(paid, 5),
          kes(100),
          kind: TransactionKind.fulizaRepayment,
          balance: 0,
        ),
        msg(
          6,
          eat(2026, 11, 6, 9),
          kes(500),
          into: true,
          kind: TransactionKind.received,
          balance: kes(297),
        ),
      ];
      expectAnchored(all);
      expect(fulizaOwedAt(mp, all, at: after(all[4])), kes(203));
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });

    test('no repayment message: the balance alone shows the repayment', () {
      final all = [
        ...drawn(),
        msg(
          4,
          paid,
          kes(1000),
          into: true,
          kind: TransactionKind.received,
          balance: kes(697),
        ),
      ];
      expectAnchored(all);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });

    test('messages out of order: the draw before the payment, the '
        'repayment before the money in', () {
      final all = [
        msg(
          1,
          t0,
          kes(500),
          into: true,
          kind: TransactionKind.received,
          balance: kes(500),
        ),
        // The draw's notice has no time of its own; the phone got it a
        // little before the payment's minute.
        msg(
          3,
          secondsAfter(pay, -30),
          kes(300),
          into: true,
          kind: TransactionKind.fulizaDraw,
          fee: kes(3),
          owed: kes(303),
        ),
        msg(2, pay, kes(800), kind: TransactionKind.paybill, balance: 0),
        msg(
          5,
          secondsAfter(paid, -40),
          kes(303),
          kind: TransactionKind.fulizaRepayment,
          balance: kes(697),
        ),
        msg(
          4,
          paid,
          kes(1000),
          into: true,
          kind: TransactionKind.received,
          balance: kes(697),
        ),
      ];
      expectAnchored(all, early: {5});
      // Read before the money it came from, the repayment takes nothing
      // from the wallet on its own.
      expect(balanceAt(mp, all, at: after(all[3])), 0);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });

    test('a full repayment that states nothing is owed clears what the app '
        'worked out', () {
      final all = [
        ...drawn(),
        // Daily charges the app has not seen: it thinks 303 is owed, M-Pesa
        // took 300 and says Fuliza is fully paid.
        msg(
          5,
          paid,
          kes(300),
          kind: TransactionKind.fulizaRepayment,
          balance: 0,
          owed: 0,
        ),
      ];
      expectAnchored(all);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });
  });

  group('what each Fuliza message counts as', () {
    test('the payment is spending in full and the draw is not income: it '
        'is Fuliza owed, with its access fee a Fuliza charge. Money in '
        'counts in full, and what repaid Fuliza moves to the debt, not to '
        'spending', () {
      final all = [
        ...drawn(),
        msg(
          4,
          paid,
          kes(1000),
          into: true,
          kind: TransactionKind.received,
          balance: kes(697),
        ),
        msg(
          5,
          secondsAfter(paid, 5),
          kes(303),
          kind: TransactionKind.fulizaRepayment,
          balance: kes(697),
        ),
      ];
      final journal = postJournal(
        accounts: [mp],
        history: all,
        categories: const {},
      );
      int line(int id, BookAccount account) => [
        for (final e in journal)
          if (e.source == JournalSource.transaction && e.sourceId == id)
            for (final l in e.lines)
              if (l.account == account) l.amountMinor,
      ].fold(0, (sum, x) => sum + x);
      final owed = BookAccount.fulizaOwed(mp.id);
      expect(line(2, BookAccount.uncategorisedSpending), kes(800));
      expect(line(3, owed), -kes(303));
      expect(line(3, BookAccount.fulizaCharges), kes(3));
      expect(line(3, BookAccount.notYetSorted), 0);
      // Money in, still to sort as income or a move: all of it.
      expect(line(4, BookAccount.notYetSorted), -kes(1000));
      expect(line(4, owed), kes(303));
      expect(line(4, BookAccount.money(mp.id)), kes(697));
      for (final account in [
        BookAccount.uncategorisedSpending,
        BookAccount.notYetSorted,
        BookAccount.fulizaCharges,
      ]) {
        expect(line(5, account), 0);
      }
    });
  });

  group('corrections never move the balance', () {
    List<LedgerEntry> repaid({bool marked = false}) => [
      msg(
        1,
        t0,
        kes(500),
        into: true,
        kind: TransactionKind.received,
        balance: kes(500),
        categoryId: marked ? 7 : null,
      ),
      msg(
        2,
        pay,
        kes(800),
        kind: TransactionKind.paybill,
        balance: 0,
        categoryId: marked ? 9 : 3,
        payeeId: marked ? 11 : null,
      ),
      msg(
        3,
        secondsAfter(pay, 20),
        kes(300),
        into: true,
        kind: TransactionKind.fulizaDraw,
        fee: kes(3),
        owed: kes(303),
      ),
      msg(
        4,
        paid,
        kes(100),
        into: true,
        kind: TransactionKind.received,
        balance: 0,
        transferAccountId: marked ? 2 : null,
      ),
      msg(
        6,
        eat(2026, 11, 6, 9),
        kes(500),
        into: true,
        kind: TransactionKind.received,
        balance: kes(297),
        hidden: marked,
      ),
    ];

    test('recategorising and marking leave every balance as it was', () {
      final plain = repaid();
      final marked = repaid(marked: true);
      for (final e in plain) {
        expect(
          balanceAt(mp, marked, at: after(e)),
          balanceAt(mp, plain, at: after(e)),
        );
        expect(
          fulizaOwedAt(mp, marked, at: after(e)),
          fulizaOwedAt(mp, plain, at: after(e)),
        );
      }
      expectAnchored(marked);
    });

    test('accepting a stated balance of 0 keeps Fuliza owed', () {
      final all = [
        ...drawn(),
        msg(
          9,
          secondsAfter(pay, 30),
          0,
          into: true,
          kind: TransactionKind.correction,
          balance: 0,
          source: TransactionSource.manual,
        ),
      ];
      expect(balanceAt(mp, all, at: after(all.last)), 0);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), kes(303));
    });

    test('Fuliza is paid clears it, as the person says', () {
      final all = [
        ...drawn(),
        msg(
          9,
          secondsAfter(pay, 30),
          kes(303),
          into: true,
          kind: TransactionKind.correction,
          balance: 0,
          source: TransactionSource.manual,
          note: fulizaPaidNote,
        ),
      ];
      expect(balanceAt(mp, all, at: after(all.last)), 0);
      expect(fulizaOwedAt(mp, all, at: after(all.last)), 0);
    });
  });

  group('a real gap', () {
    // 500, then 1,000 came in and M-Pesa says 1,350: a payment of 150 has
    // no message. Nothing was owed to Fuliza.
    List<LedgerEntry> missing() => [
      msg(
        1,
        t0,
        kes(500),
        into: true,
        kind: TransactionKind.received,
        balance: kes(500),
      ),
      msg(
        2,
        paid,
        kes(1000),
        into: true,
        kind: TransactionKind.received,
        balance: kes(1350),
      ),
    ];

    test('shows as the anchor against what the messages add up to, and the '
        'balance is still the stated one', () {
      final all = missing();
      final gap = checkAccount(mp, all).gaps.single;
      expect(gap.expectedMinor, kes(1500));
      expect(gap.reportedMinor, kes(1350));
      expectAnchored(all);
    });

    test('is never put down to Fuliza when nothing was owed', () {
      final all = missing();
      final gap = checkAccount(mp, all).gaps.single;
      expect(gapPicture(mp, gap, all).leads.whereType<FulizaLead>(), isEmpty);
    });

    test('adding the missing payment closes it without moving the balance', () {
      final all = [
        ...missing(),
        msg(
          3,
          secondsAfter(paid, -60),
          kes(150),
          source: TransactionSource.manual,
        ),
      ];
      expect(checkAccount(mp, all).gaps, isEmpty);
      expectAnchored(all);
    });
  });
}
