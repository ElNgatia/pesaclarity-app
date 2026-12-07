// A bank message's balance as it words it: a ledger balance, or one it
// does not name, is a checkpoint; an available balance is soft, shown and
// compared but never a reset nor a discrepancy. Made-up data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/mappers/transaction_mappers.dart';
import 'package:pesaclarity/src/domain/enums.dart' as app;
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/domain/ledger/balances.dart';
import 'package:pesaclarity/src/domain/ledger/bank_balances.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../domain/fixtures.dart';

ParsedTransaction _parsed(BalanceType? type) => ParsedTransaction(
  packId: 'test',
  packVersion: '0.1.0',
  ruleId: 'test-debit',
  type: TransactionType.bank,
  direction: Direction.outgoing,
  amountMinor: 10000,
  currency: 'KES',
  time: DateTime.utc(2026, 10, 1, 8),
  timeFromMessage: true,
  rawHash: 'hash',
  balanceMinor: 250000,
  balanceType: type,
);

void main() {
  group('a stored message balance', () {
    test('a ledger balance, or one not named, is a checkpoint', () {
      for (final type in [BalanceType.ledger, BalanceType.unspecified, null]) {
        final row = transactionFromParsed(_parsed(type), accountId: 1);
        expect(row.balanceAfterMinor.value, 250000, reason: '$type');
        expect(row.availableBalanceMinor.value, isNull, reason: '$type');
      }
    });

    test('an available balance is kept apart, never a checkpoint', () {
      final row = transactionFromParsed(
        _parsed(BalanceType.available),
        accountId: 1,
      );
      expect(row.balanceAfterMinor.value, isNull);
      expect(row.availableBalanceMinor.value, 250000);
    });
  });

  group('the walk', () {
    final bank = AccountOpening(
      id: 1,
      type: app.AccountType.bank,
      openingBalanceMinor: 0,
      openingDate: eat(2026, 10, 1, 0),
      openingSource: app.BalanceSource.unknown,
    );
    LedgerEntry out(DateTime at, int amount, {int? ledger, int? available}) =>
        LedgerEntry(
          id: at.millisecondsSinceEpoch,
          accountId: 1,
          occurredAt: at,
          amountMinor: amount,
          direction: app.TransactionDirection.outflow,
          kind: app.TransactionKind.bank,
          currency: 'KES',
          balanceAfterMinor: ledger,
          availableBalanceMinor: available,
        );

    test('a ledger balance resets the running balance and checks it', () {
      final all = [
        out(eat(2026, 10, 2), kes(100), ledger: kes(5000)),
        out(eat(2026, 10, 3), kes(100), ledger: kes(4800)),
      ];
      final walk = WalletWalk.of(bank, all);
      expect(walk.checkpoints.values, [kes(5000), kes(4800)]);
      final check = checkAccount(bank, all);
      expect(check.status, BalanceStatus.off);
      expect(check.latestGap!.gapMinor, -kes(100));
    });

    test('an available balance never resets it nor counts as a gap', () {
      final first = out(eat(2026, 10, 2), kes(100), ledger: kes(5000));
      // A hold of 300: available is lower than the ledger would be.
      final held = out(eat(2026, 10, 3), kes(100), available: kes(4600));
      final all = [first, held];
      final walk = WalletWalk.of(bank, all);
      expect(walk.isCheckpoint(held), isFalse);
      expect(walk.checkpoints.values, [kes(5000)]);
      final check = checkAccount(bank, all);
      expect(check.gaps, isEmpty);
      expect(check.status, BalanceStatus.matches);
      // Shown and compared: 300 less available than the records.
      expect(availableGap(held, kes(4900)), -kes(300));
      expect(availableGap(first, kes(5000)), isNull);
      // On its own it anchors nothing.
      expect(isUnanchored(bank, [held]), isTrue);
    });
  });
}
