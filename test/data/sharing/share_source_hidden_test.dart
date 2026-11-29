import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/transaction_edits.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/ledger/row_origin.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../domain/fixtures.dart';
import '../../helpers/share_phones.dart';

// Decision 0036 in a shared space: where a transaction came from, and
// whether it is hidden from totals, read the same on every phone.
// Made-up members, payees and amounts.

/// A payment read from a message on [p]'s [account].
Future<int> _read(Phone p, int account, String payee, int amount) => p.db
    .into(p.db.transactions)
    .insert(
      TransactionsCompanion.insert(
        accountId: account,
        occurredAt: eat(2026, 11, 21),
        amountMinor: kes(amount),
        direction: TransactionDirection.outflow,
        kind: const Value(TransactionKind.till),
        source: TransactionSource.sms,
        counterpartyName: Value(payee),
        receiptNo: const Value('TKS0000001'),
        messageHash: const Value('made-up-hash'),
      ),
    );

Future<TransactionRecord> _row(Phone p, String payee) => (p.db.select(
  p.db.transactions,
)..where((t) => t.counterpartyName.equals(payee))).getSingle();

Future<RowOrigin> _origin(Phone p, String payee) async {
  final row = await _row(p, payee);
  final (_, facts, _) = (await TransactionEdits(
    p.db,
    DriftTransactionsRepository(p.db),
  ).factsOf(row.id))!;
  return rowOrigin(facts);
}

void main() {
  test("a message's row reaches the others as a message, never as typed in; "
      'its code and hash stay on the phone that read it', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    await me.spend(cash, 'KPLC tokens', 1000);
    await _read(me, cash, 'KAHAWA CORNER CAFE', 3200);
    await share(me, {jane: ShareRole.member});

    final there = await _row(jane, 'KAHAWA CORNER CAFE');
    expect(there.source, TransactionSource.sms);
    expect(there.receiptNo, isNull);
    expect(there.messageHash, isNull);
    expect(await _origin(jane, 'KAHAWA CORNER CAFE'), RowOrigin.message);
    expect(await _origin(jane, 'KPLC tokens'), RowOrigin.byHand);
  });

  test('hiding syncs both ways, says so in Space history, and keeps the '
      'journal balanced on every phone', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    await _read(me, cash, 'KAHAWA CORNER CAFE', 3200);
    await share(me, {jane: ShareRole.member});

    final mine = await _row(me, 'KAHAWA CORNER CAFE');
    await TransactionEdits(
      me.db,
      DriftTransactionsRepository(me.db),
    ).setHidden(mine.id, hidden: true);
    await me.repo.recordLocalChanges();
    me.now += const Duration(minutes: 5).inMilliseconds;
    await me.sendTo(jane);
    expect((await _row(jane, 'KAHAWA CORNER CAFE')).hiddenFromTotals, isTrue);

    final lines = [
      for (final g in await jane.repo.history())
        for (final l in g.lines) l.title,
    ];
    expect(lines, contains('Achieng hid KAHAWA CORNER CAFE from totals'));
    expect(lines.where((l) => l.contains('source')), isEmpty);

    // Jane counts it again; the Owner says yes, as a Household asks for a
    // change to what someone else added, and her phone follows.
    final there = await _row(jane, 'KAHAWA CORNER CAFE');
    await TransactionEdits(
      jane.db,
      DriftTransactionsRepository(jane.db),
    ).setHidden(there.id, hidden: false);
    await jane.repo.recordLocalChanges();
    jane.now += const Duration(minutes: 10).inMilliseconds;
    await jane.sendTo(me);
    expect((await _row(me, 'KAHAWA CORNER CAFE')).hiddenFromTotals, isTrue);
    await me.repo.answer((await me.repo.toApprove()).single.id, yes: true);
    expect((await _row(me, 'KAHAWA CORNER CAFE')).hiddenFromTotals, isFalse);
    await me.sendTo(jane);
    expect((await _row(jane, 'KAHAWA CORNER CAFE')).hiddenFromTotals, isFalse);
    expect([
      for (final g in await me.repo.history())
        for (final l in g.lines) l.title,
    ], contains('Jane counted KAHAWA CORNER CAFE in totals again'));

    for (final p in [me, jane]) {
      await JournalRepository(p.db).sync();
      expect(await JournalRepository(p.db).unbalanced(), isEmpty);
    }
  });

  test("hiding someone else's row waits for approval where the space asks "
      'for it, in plain words', () async {
    final me = Phone('Wanjiku');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    await _read(me, cash, 'Taxi', 600);
    await share(me, {jane: ShareRole.member});

    final there = await _row(jane, 'Taxi');
    await TransactionEdits(
      jane.db,
      DriftTransactionsRepository(jane.db),
    ).setHidden(there.id, hidden: true);
    await jane.repo.recordLocalChanges();
    expect(
      (await jane.repo.mine()).single.mineLine,
      'you asked to hide it from totals · Waiting for approval',
    );
    // Until an approver says yes, it counts on Jane's phone too.
    expect((await _row(jane, 'Taxi')).hiddenFromTotals, isFalse);

    await jane.sendTo(me);
    final asks = await me.repo.toApprove();
    expect(asks.single.title, 'Jane wants to hide your "Taxi" from totals');
    await me.repo.answer(asks.single.id, yes: true);
    expect((await _row(me, 'Taxi')).hiddenFromTotals, isTrue);
  });

  test("a member never says where someone else's row came from", () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    await _read(me, cash, 'KAHAWA CORNER CAFE', 3200);
    await share(me, {jane: ShareRole.member});

    // Jane's phone takes the row as typed in, as an older version would,
    // then changes its category.
    await jane.db.customStatement(
      "UPDATE transactions SET source = 'manual', category_override_id = "
      "(SELECT id FROM categories WHERE key = 'eating_out') "
      "WHERE counterparty_name = 'KAHAWA CORNER CAFE'",
    );
    await jane.repo.recordLocalChanges();
    jane.now += const Duration(minutes: 5).inMilliseconds;
    await jane.sendTo(me);
    expect(
      (await _row(me, 'KAHAWA CORNER CAFE')).source,
      TransactionSource.sms,
    );
  });

  test('after the update, a phone says once where its older rows came '
      'from', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    await _read(me, cash, 'KAHAWA CORNER CAFE', 3200);
    await share(me, {jane: ShareRole.member});

    // As shared by an older version: its log never said, and Jane's phone
    // took the row as typed in.
    await me.db.customStatement(
      "UPDATE share_changes SET value = json_remove(value, '\$.source') "
      "WHERE entity = 'transaction' AND field = '+'",
    );
    await me.db.customStatement(
      "DELETE FROM app_settings WHERE key = 'share.sourcesSent'",
    );
    await jane.db.customStatement("UPDATE transactions SET source = 'manual'");

    expect(await me.repo.recordLocalChanges(), 1);
    expect(await me.repo.recordLocalChanges(), 0);
    me.now += const Duration(minutes: 5).inMilliseconds;
    await me.sendTo(jane);
    expect(await _origin(jane, 'KAHAWA CORNER CAFE'), RowOrigin.message);
  });

  test('a row typed in, deleted and put back from Recently deleted goes '
      'and comes back on the other phones, as typed in', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final cash = await me.account('Cash box');
    final id = await me.spend(cash, 'Mama Mboga', 500);
    await share(me, {jane: ShareRole.member});
    expect(await jane.payees(), contains('Mama Mboga'));

    final edits = TransactionEdits(me.db, DriftTransactionsRepository(me.db));
    await edits.delete(id);
    await me.repo.recordLocalChanges();
    me.now += const Duration(minutes: 5).inMilliseconds;
    await me.sendTo(jane);
    expect(await jane.payees(), isNot(contains('Mama Mboga')));

    expect(await edits.restoreDeleted(id), isTrue);
    await me.repo.recordLocalChanges();
    me.now += const Duration(minutes: 5).inMilliseconds;
    await me.sendTo(jane);
    expect(await jane.payees(), contains('Mama Mboga'));
    expect(await _origin(jane, 'Mama Mboga'), RowOrigin.byHand);
    for (final p in [me, jane]) {
      await JournalRepository(p.db).sync();
      expect(await JournalRepository(p.db).unbalanced(), isEmpty);
    }
  });
}
