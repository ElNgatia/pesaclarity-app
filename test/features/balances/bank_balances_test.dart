// Banks whose messages carry no balance, such as Co-op or KCB: unknown
// until the person sets one, never a negative made up from zero; a
// balance set today places the history by working back from it; money
// sent from M-Pesa counts on the bank while its message is awaited, and
// once. Made-up data only.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/balances_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/journal_balances.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/features/balances/application/balances_providers.dart';
import 'package:pesaclarity/src/features/balances/application/bank_balance_actions.dart';

import '../../domain/fixtures.dart';
import '../../helpers/spaces_harness.dart';
import '../../helpers/test_app.dart';

final _journal = FutureProvider<JournalBalances>(readJournal);

void main() {
  late AppDatabase db;
  late ProviderContainer c;
  late int mpesa;
  late int kcb;
  var now = eat(2026, 11, 20, 9);
  var n = 0;

  TransactionsCompanion tx(
    int accountId,
    DateTime at,
    int amount, {
    bool out = true,
    TransactionKind kind = TransactionKind.bank,
    int? balance,
    PayeeIdentifierKind? payKind,
    String? payValue,
  }) => TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: at,
    amountMinor: amount,
    direction: out ? TransactionDirection.outflow : TransactionDirection.inflow,
    kind: Value(kind),
    source: TransactionSource.sms,
    dedupeKey: Value('bank-${n++}'),
    receiptNo: Value('TSTBANK${n.toString().padLeft(4, '0')}'),
    balanceAfterMinor: Value(balance),
    counterpartyKind: Value(payKind),
    counterpartyValue: Value(payValue),
  );

  Future<void> add(List<TransactionsCompanion> rows) async {
    await DriftTransactionsRepository(db).addNew(rows);
    await settle(100);
  }

  Future<BalancesOverview> overview() =>
      c.read(balancesOverviewProvider.future);
  Future<AccountBalance> bank() async => (await overview()).byId(kcb)!;

  setUp(() async {
    now = eat(2026, 11, 20, 9);
    db = openTestDatabase();
    mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    kcb = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'KCB',
            type: AccountType.bank,
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('kcb'),
            reference: const Value('0123457890'),
            // As a bank made from its first message opens: unknown.
            openingBalanceMinor: const Value(null),
            openingBalanceSource: const Value(BalanceSource.unknown),
          ),
        );
    await add([
      tx(
        mpesa,
        eat(2026, 11, 2),
        kes(500),
        kind: TransactionKind.till,
        balance: kes(9500),
      ),
      // Salary in, then more out than came in: from zero, KCB goes below.
      tx(kcb, eat(2026, 11, 3), kes(50000), out: false),
      tx(kcb, eat(2026, 11, 5), kes(70000)),
    ]);
    c = twoSpaces(personal: db, other: openTestDatabase(), clock: () => now);
    for (final p in [balancesOverviewProvider, onHandProvider, _journal]) {
      final sub = c.listen(p, (_, _) {});
      addTearDown(sub.close);
    }
  });

  test('a bank with no balance in its messages is unknown, never a '
      'negative, and every total leaves it out', () async {
    final o = await overview();
    final b = o.byId(kcb)!;
    expect(b.unknown, isTrue);
    expect(o.unknown.map((a) => a.account.id), [kcb]);
    expect(o.totalMinor('KES'), kes(9500));
    expect((await c.read(onHandProvider.future))!.accountsMinor, kes(9500));
    expect(o.byId(mpesa)!.unknown, isFalse);
    expect(b.check.status, BalanceStatus.notReported);
    expect(b.entryCount, 2);
  });

  test(
    'a balance set today derives the opening and keeps the history',
    () async {
      final before = await db.select(db.transactions).get();
      await recordBalanceToday(
        c.read(balancesRepositoryProvider),
        await bank(),
        kes(52300),
        at: now,
      );
      await settle(100);

      final b = await bank();
      expect(b.unknown, isFalse);
      expect(b.heldMinor, kes(52300));
      expect((await overview()).totalMinor('KES'), kes(9500 + 52300));

      // Every recorded transaction is as it was; the one row added books
      // nothing, it only states the balance.
      final after = await db.select(db.transactions).get();
      for (final row in before) {
        final same = after.singleWhere((r) => r.id == row.id);
        expect(same.amountMinor, row.amountMinor);
        expect(same.occurredAt, row.occurredAt);
      }
      final added = after.where((r) => !before.any((x) => x.id == r.id)).single;
      expect(added.kind, TransactionKind.correction);
      expect(added.amountMinor, 0);
      expect(added.balanceAfterMinor, kes(52300));

      // Worked back: it held 72,300 before the salary.
      final journal = await c.read(_journal.future);
      final opening = (await overview()).byId(kcb)!.opening;
      expect(journal.walletAt(opening, at: eat(2026, 11, 2)), kes(72300));
      expect(journal.walletAt(opening, at: eat(2026, 11, 4)), kes(122300));
      final account = await (db.select(
        db.accounts,
      )..where((a) => a.id.equals(kcb))).getSingle();
      // Its stored opening stays unknown: the working back is derived.
      expect(account.openingBalanceMinor, isNull);
    },
  );

  test('money sent from M-Pesa waits on the bank, and the bank\'s own '
      'message replaces it without counting twice', () async {
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      await bank(),
      kes(20000),
      at: eat(2026, 11, 10),
    );
    // The M-Pesa message prints KCB's number masked differently from how
    // KCB's own messages print it: the last digits still name it.
    await add([
      tx(
        mpesa,
        eat(2026, 11, 18, 10),
        kes(5000),
        kind: TransactionKind.paybill,
        balance: kes(4500),
        payKind: PayeeIdentifierKind.paybill,
        payValue: '522522#123***7890',
      ),
    ]);
    final sent = await (db.select(
      db.transactions,
    )..where((t) => t.accountId.equals(mpesa))).get();
    expect(sent.last.transferAccountId, kcb);

    var b = await bank();
    expect(b.waiting, hasLength(1));
    expect(b.heldMinor, kes(25000));
    expect((await overview()).totalMinor('KES'), kes(4500 + 25000));
    // Home's On hand counts it on the bank as Balances does.
    expect(
      (await c.read(onHandProvider.future))!.accountsMinor,
      kes(4500 + 25000),
    );

    // KCB's message, twenty minutes later: the same money.
    await add([tx(kcb, eat(2026, 11, 18, 10, 20), kes(5000), out: false)]);
    b = await bank();
    expect(b.waiting, isEmpty);
    expect(b.heldMinor, kes(25000));
    expect((await overview()).totalMinor('KES'), kes(4500 + 25000));
  });

  Future<void> sendToKcb(DateTime at) => add([
    tx(
      mpesa,
      at,
      kes(5000),
      kind: TransactionKind.paybill,
      balance: kes(4500),
      payKind: PayeeIdentifierKind.paybill,
      payValue: '522522#0123457890',
    ),
  ]);

  test('a balance set while money waits counts it once, before and after '
      "the bank's message", () async {
    await sendToKcb(eat(2026, 11, 18, 10));
    expect((await bank()).waiting, hasLength(1));
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      await bank(),
      kes(30000),
      at: now,
    );
    await settle(100);
    // A balance stated after the money left already holds it.
    var b = await bank();
    expect(b.waiting, isEmpty);
    expect(b.heldMinor, kes(30000));

    await add([tx(kcb, eat(2026, 11, 20, 10), kes(5000), out: false)]);
    b = await bank();
    expect(b.waiting, isEmpty);
    expect(b.heldMinor, kes(30000));
  });

  test('Yes, matches while money waits does not count it twice when the '
      "bank's message comes later", () async {
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      await bank(),
      kes(20000),
      at: eat(2026, 11, 10),
    );
    await sendToKcb(eat(2026, 11, 19, 10));
    var b = await bank();
    expect(b.heldMinor, kes(25000));

    // Confirms the 25,000 shown, then KCB's message for the 5,000 comes.
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      b,
      b.heldMinor,
      at: now,
    );
    await settle(100);
    b = await bank();
    expect(b.heldMinor, kes(25000));
    expect(b.waiting, isEmpty);

    await add([tx(kcb, eat(2026, 11, 20, 11), kes(5000), out: false)]);
    b = await bank();
    expect(b.waiting, isEmpty);
    expect(b.heldMinor, kes(25000));
    expect((await overview()).totalMinor('KES'), kes(4500 + 25000));
  });

  test('Still right? asks a month after the last set, and Yes starts the '
      'month again', () async {
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      await bank(),
      kes(10000),
      at: now,
    );
    await settle(100);
    expect((await bank()).stillRightDue, isFalse);

    now = now.add(const Duration(days: 29));
    c.invalidate(balancesOverviewProvider);
    expect((await bank()).stillRightDue, isFalse);

    now = now.add(const Duration(days: 2));
    c.invalidate(balancesOverviewProvider);
    final due = await bank();
    expect(due.stillRightDue, isTrue);
    expect((await overview()).stillRight?.account.id, kcb);

    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      due,
      due.heldMinor,
      at: now,
    );
    await settle(100);
    expect((await bank()).stillRightDue, isFalse);
    expect((await bank()).heldMinor, kes(10000));
  });

  test("a bank with a balance set is checked: a later set that doesn't "
      'follow is a gap', () async {
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      await bank(),
      kes(10000),
      at: eat(2026, 11, 6),
    );
    await settle(100);
    expect((await bank()).check.status, BalanceStatus.matches);

    await add([tx(kcb, eat(2026, 11, 8), kes(1000))]);
    // The bank says 8,000, the records 9,000: 1,000 missing.
    final b = await bank();
    await recordBalanceToday(
      c.read(balancesRepositoryProvider),
      b,
      kes(8000),
      at: now,
    );
    await settle(100);
    final checked = await bank();
    expect(checked.heldMinor, kes(8000));
    expect(checked.check.status, BalanceStatus.off);
    expect(checked.check.latestGap!.gapMinor, -kes(1000));
  });
}
