import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/mappers/review_mappers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repair.dart';
import 'package:pesaclarity/src/data/repositories/balances_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/features/review/application/review_providers.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

// Money the person says moved to an account that gets no messages, such as
// cash: no message will bring its other side.
void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late int mpesa;
  late int cash;
  final end = eat(2026, 12, 1, 0);

  setUp(() async {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
    mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingBalanceMinor: Value(kes(10000)),
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    cash = await DriftBalancesRepository(db).addAccount(
      name: 'Cash',
      type: AccountType.cash,
      currency: 'KES',
      balanceMinor: 0,
      at: eat(2026, 11, 1, 0),
    );
  });

  var n = 0;
  Future<int> sent(int amount, {bool inflow = false}) async {
    await transactions.addNew([
      TransactionsCompanion.insert(
        accountId: mpesa,
        occurredAt: eat(2026, 11, 10, 12, n),
        amountMinor: amount,
        direction: inflow
            ? TransactionDirection.inflow
            : TransactionDirection.outflow,
        kind: Value(inflow ? TransactionKind.received : TransactionKind.sent),
        source: TransactionSource.sms,
        receiptNo: Value('TJE000000${n++}'),
        counterpartyName: const Value('JAMES SHOPKEEPER'),
      ),
    ]);
    return (await (db.select(db.transactions)
              ..where((t) => t.accountId.equals(mpesa))
              ..orderBy([(t) => OrderingTerm.desc(t.id)])
              ..limit(1))
            .getSingle())
        .id;
  }

  Future<({int mpesa, int cash, int inTransit, int spending})> figures() async {
    final balances = await JournalRepository(db, clock: () => end).read();
    final openings = await DriftAccountsRepository(db).openings();
    int held(int id) =>
        balances.heldAt(openings.singleWhere((o) => o.id == id), at: end);
    final totals = LedgerTotals.of(
      await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
      ),
      from: eat(2026, 11, 1, 0),
      to: end,
      journal: balances,
    );
    return (
      mpesa: held(mpesa),
      cash: held(cash),
      inTransit: balances.balanceOf(
        BookAccount.moneyInTransit,
        currency: 'KES',
      ),
      spending: totals.spendingMinor,
    );
  }

  Future<List<TransactionRecord>> onCash() => (db.select(
    db.transactions,
  )..where((t) => t.accountId.equals(cash))).get();

  test('money sent from M-Pesa to cash arrives in cash at once', () async {
    final id = await sent(kes(3000));
    await transactions.setTransferAccount(id, cash);

    expect(await figures(), (
      mpesa: kes(7000),
      cash: kes(3000),
      inTransit: 0,
      spending: 0,
    ));
  });

  test('money into M-Pesa from cash leaves cash', () async {
    await DriftBalancesRepository(db).setBalance(
      cash,
      statedMinor: kes(5000),
      differenceMinor: kes(5000),
      at: eat(2026, 11, 2),
      currency: 'KES',
    );
    final id = await sent(kes(2000), inflow: true);
    await transactions.setTransferAccount(id, cash);

    final now = await figures();
    expect((now.mpesa, now.cash, now.inTransit), (kes(12000), kes(3000), 0));
  });

  test('naming another account moves the side, clearing it or unmatching '
      'takes it away', () async {
    final pocket = await DriftBalancesRepository(db).addAccount(
      name: 'Pocket money',
      type: AccountType.other,
      currency: 'KES',
      balanceMinor: 0,
      at: eat(2026, 11, 1, 0),
    );
    final id = await sent(kes(3000));
    await transactions.setTransferAccount(id, cash);
    await transactions.setTransferAccount(id, pocket);
    expect(await onCash(), isEmpty);
    expect((await figures()).mpesa, kes(7000));

    await transactions.setTransferAccount(id, null);
    expect((await figures()).spending, kes(3000));
    expect(await db.select(db.transactions).get(), hasLength(1));

    await transactions.setTransferAccount(id, cash);
    await transactions.unmatch(id);
    expect(await onCash(), isEmpty);
    expect(await figures(), (
      mpesa: kes(7000),
      cash: 0,
      inTransit: 0,
      spending: kes(3000),
    ));
  });

  test('the repair on update gives money an earlier version left waiting '
      'for cash its side there', () async {
    final id = await sent(kes(3000));
    // As the earlier version stored it: named, with nothing on cash.
    await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(transferAccountId: Value(cash)),
    );
    await JournalRepository(db).sync();
    expect((await figures()).cash, 0);

    final repaired = await repairBalances(db);

    expect(repaired.quietSides, 1);
    expect(await figures(), (
      mpesa: kes(7000),
      cash: kes(3000),
      inTransit: 0,
      spending: 0,
    ));
    await repairBalances(db);
    expect(await onCash(), hasLength(1));
  });

  test('the repair pairs a waiting send with the cash the person typed for '
      'it, rather than adding it again', () async {
    final id = await sent(kes(3000));
    // As the earlier version stored it: named, with nothing on cash, and
    // the person typed the 3,000 on cash themselves that evening.
    await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(transferAccountId: Value(cash)),
    );
    final typed = await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: cash,
            occurredAt: eat(2026, 11, 10, 19),
            amountMinor: kes(3000),
            direction: TransactionDirection.inflow,
            source: TransactionSource.manual,
          ),
        );

    final repaired = await repairBalances(db);

    expect(repaired.quietSides, 0);
    expect([for (final r in await onCash()) r.id], [typed]);
    expect(await figures(), (
      mpesa: kes(7000),
      cash: kes(3000),
      inTransit: 0,
      spending: 0,
    ));
  });

  test(
    'a message checked in review as money moved to cash arrives in cash',
    () async {
      final c = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(c.dispose);
      await db
          .into(db.reviewItems)
          .insert(
            ReviewItemsCompanion.insert(
              institutionId: 'mpesa',
              sender: 'MPESA',
              receivedAt: eat(2026, 11, 10),
              messageHash: 'checked',
              body: const Value('A message the reader could not read'),
              reason: 'no rule matched',
            ),
          );
      final item = await db.select(db.reviewItems).getSingle();

      await c
          .read(reviewControllerProvider)
          .confirmOwnTransfer(
            item.toInfo(),
            messageIsFrom: true,
            otherAccountId: cash,
            amountMinor: kes(3000),
            feeMinor: 0,
            at: eat(2026, 11, 10),
            currency: 'KES',
          );

      expect(await onCash(), hasLength(1));
      expect(await figures(), (
        mpesa: kes(7000),
        cash: kes(3000),
        inTransit: 0,
        spending: 0,
      ));
    },
  );
}
