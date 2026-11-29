import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/payee_merges_repository.dart';
import 'package:pesaclarity/src/data/repositories/payees_repository.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';
import 'package:pesaclarity/src/domain/payees/payee_merge.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../domain/fixtures.dart';
import '../../helpers/share_phones.dart';

/// Every name and number here is made up.
void main() {
  test('in a shared space a merge and a split are the phone\'s own: they '
      'change nothing the space shares, so nothing waits or is sent', () async {
    final me = Phone('Wanjiku');
    final jane = Phone('Jane Wairimu');
    await me.account('Household M-Pesa');
    await share(me, {jane: ShareRole.member});
    final mpesa = (await jane.db.select(jane.db.accounts).getSingle()).id;
    // Wanjiku's own, sent to Jane: a name and no number.
    final cash = (await me.db.select(me.db.accounts).getSingle()).id;
    await me.spend(cash, 'JOHN KAMAU', 900);
    await me.sendTo(jane);

    // Jane's messages from two numbers that print the same name.
    Future<void> sent(String number, int day) => jane.db
        .into(jane.db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: mpesa,
            occurredAt: eat(2026, 11, day),
            amountMinor: kes(1500),
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.sent),
            source: TransactionSource.sms,
            counterpartyName: const Value('JOHN KAMAU'),
            counterpartyKind: const Value(PayeeIdentifierKind.phone),
            counterpartyValue: Value(number),
          ),
        );
    await sent('0700***001', 20);
    await sent('0700***002', 21);
    final john = await DriftPayeesRepository(jane.db).name(
      const PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***002'),
      displayName: 'John Kamau',
    );
    final rent = (await (jane.db.select(
      jane.db.categories,
    )..where((c) => c.key.equals('rent'))).getSingle()).id;
    await jane.db
        .into(jane.db.categoryCorrections)
        .insert(
          CategoryCorrectionsCompanion.insert(
            payeeKey: 'id:phone:0700***001',
            categoryId: rent,
            updatedAt: eat(2026, 11, 21),
          ),
        );
    await jane.repo.recordLocalChanges();
    await jane.sendTo(me);
    final shared = await me.payees();
    final log = await jane.db.select(jane.db.shareChanges).get();

    final repo = PayeeMergesRepository(jane.db);
    final merged = await repo.merge(
      planMerge(
        (await repo.partyOfPayee(john))!,
        await repo.partyOfNumber(
          const PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001'),
        ),
      )!,
      at: eat(2026, 11, 22),
    );
    expect(merged.numberCount, 2);
    expect(await jane.repo.recordLocalChanges(), 0);
    // Wanjiku's transaction has a name and no number: no payee reaches it.
    final hers = await (jane.db.select(
      jane.db.transactions,
    )..where((t) => t.counterpartyKind.isNull())).getSingle();
    expect(hers.payeeId, isNull);

    await repo.split(merged.mergeId);
    expect(await jane.repo.recordLocalChanges(), 0);
    expect(await jane.db.select(jane.db.shareChanges).get(), log);
    await jane.sendTo(me);
    expect(await me.payees(), shared);
  });
}
