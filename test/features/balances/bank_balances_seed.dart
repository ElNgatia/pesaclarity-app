import 'package:drift/drift.dart' show Value;
import 'package:pesaclarity/src/data/database/app_database.dart';

import '../../domain/fixtures.dart';

/// Ids of the banks [seedBanks] makes.
typedef SeededBanks = ({int mpesa, int coop, int kcb});

/// Made-up banks around Saturday 14 November 2026: M-Pesa, whose messages
/// print its balance; Co-op ·7890, whose messages print none and whose
/// balance the person set on 10 October, so it is due a "Still right?";
/// KCB ·1234, whose messages print none and whose balance nobody set, with
/// more out than in, so from zero it would show below zero. M-Pesa sent
/// Co-op 5,000 this morning and Co-op's message has not come yet.
Future<SeededBanks> seedBanks(AppDatabase db) async {
  Future<int> account(
    String name,
    AccountType type,
    String institution,
    String? reference,
  ) => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: name,
          type: type,
          openingDate: eat(2026, 9, 1, 0),
          institutionId: Value(institution),
          reference: Value(reference),
          // Banks open as one made from its first message: unknown.
          openingBalanceMinor: type == AccountType.bank
              ? const Value(null)
              : const Value.absent(),
          openingBalanceSource: type == AccountType.bank
              ? const Value(BalanceSource.unknown)
              : const Value.absent(),
        ),
      );
  final mpesa = await account('M-Pesa', AccountType.mpesa, 'mpesa', null);
  final coop = await account(
    'Co-op ·7890',
    AccountType.bank,
    'coop',
    '0112***7890',
  );
  final kcb = await account('KCB ·1234', AccountType.bank, 'kcb', '1234');

  var n = 0;
  Future<int> tx(
    int accountId,
    DateTime at,
    int amount, {
    bool out = true,
    TransactionKind kind = TransactionKind.bank,
    int? balance,
    int? toAccount,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: accountId,
          occurredAt: at,
          amountMinor: amount,
          direction: out
              ? TransactionDirection.outflow
              : TransactionDirection.inflow,
          kind: Value(kind),
          source: kind == TransactionKind.correction
              ? TransactionSource.manual
              : TransactionSource.sms,
          dedupeKey: Value('banks-${n++}'),
          balanceAfterMinor: Value(balance),
          transferAccountId: Value(toAccount),
        ),
      );

  await tx(
    mpesa,
    eat(2026, 11, 2),
    kes(800),
    kind: TransactionKind.till,
    balance: kes(8210),
  );
  await tx(coop, eat(2026, 10, 1), kes(30000), out: false);
  // The balance the person set on Co-op: a checkpoint that books nothing.
  await tx(
    coop,
    eat(2026, 10, 10),
    0,
    out: false,
    kind: TransactionKind.correction,
    balance: kes(18450),
  );
  await tx(kcb, eat(2026, 10, 3), kes(40000), out: false);
  await tx(kcb, eat(2026, 10, 20), kes(52000));
  await tx(
    mpesa,
    eat(2026, 11, 14, 8, 5),
    kes(5000),
    kind: TransactionKind.paybill,
    balance: kes(3210),
    toAccount: coop,
  );
  return (mpesa: mpesa, coop: coop, kcb: kcb);
}
