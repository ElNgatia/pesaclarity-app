// Banks whose messages carry no balance, read from their entries alone.
// Made-up data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/accounts/account_reference.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/domain/ledger/balances.dart';
import 'package:pesaclarity/src/domain/ledger/bank_balances.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';

import '../fixtures.dart';

void main() {
  final bank = AccountOpening(
    id: 2,
    type: AccountType.bank,
    openingBalanceMinor: 0,
    openingDate: eat(2026, 11, 1, 0),
    openingSource: BalanceSource.unknown,
  );
  final salary = inflow(at: eat(2026, 11, 3), amount: kes(50000), accountId: 2);
  final rent = entry(at: eat(2026, 11, 5), amount: kes(70000), accountId: 2);

  LedgerEntry setAt(DateTime at, int balance) => entry(
    at: at,
    amount: 0,
    kind: TransactionKind.correction,
    accountId: 2,
    balanceAfter: balance,
  );

  group('a bank with no balance in its messages', () {
    test('is unanchored until a balance is set or it opens with one', () {
      expect(reportsNoBalance(bank, [salary, rent]), isTrue);
      expect(isUnanchored(bank, [salary, rent]), isTrue);
      expect(
        isUnanchored(bank, [salary, rent, setAt(eat(2026, 11, 20), kes(10))]),
        isFalse,
      );
      final opened = AccountOpening(
        id: 2,
        type: AccountType.bank,
        openingBalanceMinor: kes(100),
        openingDate: eat(2026, 11, 1, 0),
      );
      expect(isUnanchored(opened, [salary, rent]), isFalse);
    });

    test('is anchored by a message that carries a balance', () {
      final told = entry(
        at: eat(2026, 11, 6),
        amount: kes(10),
        accountId: 2,
        balanceAfter: kes(100),
      );
      expect(reportsNoBalance(bank, [salary, told]), isFalse);
      expect(isUnanchored(bank, [salary, told]), isFalse);
    });

    test('a typed opening of 0 is known', () {
      final typed = AccountOpening(
        id: 2,
        type: AccountType.bank,
        openingBalanceMinor: 0,
        openingDate: eat(2026, 11, 1, 0),
        openingSource: BalanceSource.userSet,
      );
      expect(isUnanchored(typed, [salary, rent]), isFalse);
    });

    test('M-Pesa and cash are never asked', () {
      for (final type in [AccountType.mpesa, AccountType.cash]) {
        final other = AccountOpening(
          id: 2,
          type: type,
          openingBalanceMinor: 0,
          openingDate: eat(2026, 11, 1, 0),
        );
        expect(isUnanchored(other, [salary, rent]), isFalse);
      }
    });
  });

  test('Still right? at most once a month after the last set', () {
    final all = [salary, rent, setAt(eat(2026, 11, 10), kes(5000))];
    expect(stillRightDue(bank, all, eat(2026, 12, 9, 11)), isFalse);
    expect(stillRightDue(bank, all, eat(2026, 12, 10)), isTrue);
    expect(stillRightDue(bank, [salary, rent], eat(2027, 1, 1)), isFalse);
  });

  group('masked account numbers', () {
    AccountReference ref(String s) => AccountReference.tryParse(s)!;

    test('match on their last visible digits', () {
      expect(ref('123***7890').sameAs(ref('0123457890')), isFalse);
      expect(ref('123***7890').sameEnding(ref('0123457890')), isTrue);
      expect(ref('***7890').sameEnding(ref('01******7890')), isTrue);
    });

    test('never on fewer than four digits or other endings', () {
      expect(ref('12***890').sameEnding(ref('0123457890')), isFalse);
      expect(ref('123***7891').sameEnding(ref('0123457890')), isFalse);
      // Two numbers printed in full must be the same number.
      expect(ref('9993457890').sameEnding(ref('0123457890')), isFalse);
    });
  });

  group('reconciliation', () {
    LedgerEntry sms(DateTime at, int amount, {bool out = true, int? after}) =>
        LedgerEntry(
          id: at.millisecondsSinceEpoch,
          accountId: 2,
          occurredAt: at,
          amountMinor: amount,
          direction: out
              ? TransactionDirection.outflow
              : TransactionDirection.inflow,
          kind: TransactionKind.bank,
          currency: 'KES',
          balanceAfterMinor: after,
        );

    test('a first transaction out leaves the balance unknown', () {
      final all = [sms(eat(2026, 11, 2), kes(900))];
      expect(balanceState(bank, all), BalanceState.unknown);
    });

    test('a first transaction in leaves the balance unknown', () {
      final all = [sms(eat(2026, 11, 2), kes(900), out: false)];
      expect(balanceState(bank, all), BalanceState.unknown);
    });

    test('a first transaction with a balance is a checkpoint', () {
      final first = sms(eat(2026, 11, 2), kes(900), after: kes(4100));
      expect(balanceState(bank, [first]), BalanceState.known);
      expect(anchorSource(bank, [first]), BalanceSource.bankReported);
      expect(WalletWalk.of(bank, [first]).isCheckpoint(first), isTrue);
    });

    test('messages not read since the anchor flag the history', () {
      final first = sms(eat(2026, 11, 2), kes(900), after: kes(4100));
      expect(
        balanceState(bank, [first], unreadSince: [eat(2026, 11, 5)]),
        BalanceState.incomplete,
      );
      // Long before the anchor: the balance already holds it.
      expect(
        balanceState(bank, [first], unreadSince: [eat(2026, 10, 1)]),
        BalanceState.known,
      );
      expect(
        balanceState(bank, [first], unresolvedGap: true),
        BalanceState.incomplete,
      );
    });

    test('a reported balance that differs from the records is a '
        'discrepancy, not absorbed', () {
      final all = [
        sms(eat(2026, 11, 2), kes(900), after: kes(4100)),
        sms(eat(2026, 11, 3), kes(100), after: kes(3500)),
      ];
      final check = checkAccount(bank, all);
      expect(check.status, BalanceStatus.off);
      expect(check.latestGap!.gapMinor, -kes(500));
    });

    test('a verified balance below zero is overdrawn', () {
      final all = [sms(eat(2026, 11, 2), kes(900), after: -kes(300))];
      expect(isOverdrawn(bank, all, -kes(300)), isTrue);
      final set = [salary, rent, setAt(eat(2026, 11, 6), -kes(50))];
      expect(isOverdrawn(bank, set, -kes(50)), isTrue);
    });

    test('an unknown opening is never overdrawn', () {
      expect(isOverdrawn(bank, [salary, rent], -kes(20000)), isFalse);
      final statement = AccountOpening(
        id: 2,
        type: AccountType.bank,
        openingBalanceMinor: -kes(10),
        openingDate: eat(2026, 11, 1, 0),
        openingSource: BalanceSource.statementImported,
      );
      expect(isOverdrawn(statement, [rent], -kes(70010)), isFalse);
    });
  });
}
