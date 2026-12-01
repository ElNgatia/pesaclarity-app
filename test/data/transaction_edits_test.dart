import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/balances_repository.dart';
import 'package:pesaclarity/src/data/repositories/category_seeds.dart';
import 'package:pesaclarity/src/data/repositories/export_repository.dart';
import 'package:pesaclarity/src/data/repositories/firefly_triggers.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/loan_links_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_reads_repository.dart';
import 'package:pesaclarity/src/data/repositories/plan_repository.dart';
import 'package:pesaclarity/src/data/repositories/quick_records_repository.dart';
import 'package:pesaclarity/src/data/repositories/sacco_repository.dart';
import 'package:pesaclarity/src/data/repositories/sales_repository.dart';
import 'package:pesaclarity/src/data/repositories/tags_repository.dart';
import 'package:pesaclarity/src/data/repositories/transaction_edits.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/export/export_tables.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_role.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/domain/ledger/row_origin.dart';
import 'package:pesaclarity/src/domain/ledger/transaction_changes.dart';
import 'package:pesaclarity/src/domain/plan/month_snapshot.dart';
import 'package:pesaclarity/src/domain/sales/sale_parts.dart';
import 'package:pesaclarity/src/domain/spaces/space_categories.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

// Made-up accounts, names, receipts and amounts.

void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late TransactionEdits edits;
  late JournalRepository journal;
  late int mpesa;
  late int cash;
  late int bank;
  var receipts = 0;

  Future<int> account(String name, AccountType type, {String? product}) => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: name,
          type: type,
          openingDate: eat(2026, 1, 1),
          openingBalanceMinor: Value(kes(50000)),
          product: Value(product),
        ),
      );

  setUp(() async {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
    edits = TransactionEdits(db, transactions);
    journal = JournalRepository(db, clock: () => eat(2026, 12, 1));
    mpesa = await account('M-Pesa', AccountType.mpesa);
    cash = await account('Cash', AccountType.cash);
    bank = await account('KCB', AccountType.bank);
  });

  /// One typed in from Activity's +, as the add form stores it.
  Future<int> byHand(
    int shillings, {
    DateTime? at,
    int? accountId,
    String? name = 'Mama Mboga',
    TransactionDirection direction = TransactionDirection.outflow,
    TransactionKind? kind,
    int? categoryId,
  }) => transactions.add(
    TransactionsCompanion.insert(
      accountId: accountId ?? cash,
      occurredAt: at ?? eat(2026, 11, 19, 8, 15),
      amountMinor: kes(shillings),
      direction: direction,
      kind: Value(kind),
      source: TransactionSource.manual,
      counterpartyName: Value(name),
      categoryOverrideId: Value(categoryId),
    ),
  );

  /// One read from a message.
  TransactionsCompanion message(
    int accountId,
    DateTime at,
    int shillings,
    TransactionDirection direction, {
    TransactionKind kind = TransactionKind.sent,
    TransactionSource source = TransactionSource.sms,
    String? name,
  }) {
    final receipt = 'TKE${(++receipts).toString().padLeft(7, '0')}';
    return TransactionsCompanion.insert(
      accountId: accountId,
      occurredAt: at,
      amountMinor: kes(shillings),
      direction: direction,
      kind: Value(kind),
      source: source,
      counterpartyName: Value(name),
      receiptNo: Value(receipt),
      messageHash: Value('hash-$receipt'),
      dedupeKey: Value('$receipt|${kes(shillings)}'),
    );
  }

  Future<TransactionRecord?> row(int id) => (db.select(
    db.transactions,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<List<TransactionRecord>> rowsOn(int accountId) => (db.select(
    db.transactions,
  )..where((t) => t.accountId.equals(accountId))).get();

  Future<RowOrigin> originOf(int id, {bool keptToOthers = false}) async {
    final (_, facts, _) = (await edits.factsOf(id))!;
    return rowOrigin(facts.withKeptToOthers(keptToOthers));
  }

  TransactionChanges changesOf(
    TransactionRecord r, {
    int? amount,
    DateTime? at,
    int? accountId,
    String? name,
    int? categoryId,
    TransactionDirection? direction,
  }) => TransactionChanges(
    accountId: accountId ?? r.accountId,
    occurredAt: at ?? r.occurredAt,
    amountMinor: amount == null ? r.amountMinor : kes(amount),
    currency: r.currency,
    direction: direction ?? r.direction,
    counterpartyName: name ?? r.counterpartyName,
    categoryId: categoryId ?? r.categoryOverrideId,
  );

  group('the rule, against every writer that stores a row as typed in', () {
    test("Activity's +, Add what's missing and a Fuliza repayment added on "
        'a gap are typed in by hand', () async {
      expect(await originOf(await byHand(500)), RowOrigin.byHand);
      for (final kind in [
        TransactionKind.sent,
        TransactionKind.airtime,
        TransactionKind.charge,
        TransactionKind.received,
        TransactionKind.reversal,
      ]) {
        final id = await byHand(200, accountId: mpesa, kind: kind);
        expect(await originOf(id), RowOrigin.byHand, reason: kind.name);
      }
      final fuliza = await DriftBalancesRepository(db).addFulizaRepayment(
        mpesa,
        amountMinor: kes(300),
        at: eat(2026, 11, 18),
        currency: 'KES',
      );
      expect(await originOf(fuliza), RowOrigin.byHand);
    });

    test(
      'one typed in and matched as an own transfer is still by hand',
      () async {
        final out = await byHand(1000);
        final into = await transactions.add(
          message(
            bank,
            eat(2026, 11, 19, 8, 20),
            1000,
            TransactionDirection.inflow,
          ),
        );
        await transactions.match(out, into);
        expect((await row(out))!.transferPairId, into);
        expect(await originOf(out), RowOrigin.byHand);
        expect(await originOf(into), RowOrigin.message);
      },
    );

    test('balance corrections are corrections', () async {
      final balances = DriftBalancesRepository(db);
      final set = await balances.setBalance(
        mpesa,
        statedMinor: kes(100),
        differenceMinor: kes(-20),
        at: eat(2026, 11, 2),
        currency: 'KES',
      );
      final gap = await balances.addGapCorrection(
        mpesa,
        differenceMinor: kes(15),
        at: eat(2026, 11, 3),
        currency: 'KES',
      );
      final paid = await balances.markFulizaPaid(
        mpesa,
        walletMinor: 0,
        owedMinor: kes(40),
        at: eat(2026, 11, 4),
        currency: 'KES',
      );
      for (final id in [set, gap, paid]) {
        expect(await originOf(id), RowOrigin.correction);
      }
    });

    test("an agent withdrawal's cash side follows its message", () async {
      await transactions.addNew([
        message(
          mpesa,
          eat(2026, 11, 5),
          2000,
          TransactionDirection.outflow,
          kind: TransactionKind.withdrawal,
          name: 'AGENT 0001',
        ),
      ]);
      final withdrawal = (await rowsOn(mpesa)).single;
      final side = await row(withdrawal.transferPairId!);
      expect(side!.source, TransactionSource.manual);
      expect(await originOf(side.id), RowOrigin.agentCash);
      expect(await originOf(withdrawal.id), RowOrigin.message);
    });

    test('the side written on cash for money sent there follows its '
        'payment; the payment typed in is still by hand', () async {
      final out = await transactions.add(
        message(mpesa, eat(2026, 11, 10), 1500, TransactionDirection.outflow),
      );
      await transactions.setTransferAccount(out, cash);
      final side = (await rowsOn(cash)).single;
      expect(side.source, TransactionSource.manual);
      expect(side.transferPairId, out);
      expect(await originOf(side.id), RowOrigin.quietSide);
      expect(await originOf(out), RowOrigin.message);

      final typed = await byHand(800, accountId: bank);
      await transactions.setTransferAccount(typed, cash);
      expect(await rowsOn(cash), hasLength(2));
      expect(await originOf(typed), RowOrigin.byHand);
    });

    test("a SACCO's deposit and loan part, and a savings app's entries, "
        'follow their payments', () async {
      final sacco = await SaccoRepository(db).add(
        name: 'Mwangaza SACCO',
        currency: 'KES',
        paybill: '400 222',
        depositsMinor: kes(1000),
        sharesMinor: 0,
        contributionMinor: kes(3000),
        at: eat(2026, 11, 1, 9),
        loan: const SaccoLoanInput(
          owedMinor: 1500000,
          monthlyMinor: 650000,
          checkOff: false,
        ),
      );
      // Sent from "Add what's missing" to the SACCO's name.
      await byHand(
        9500,
        name: 'Mwangaza SACCO',
        kind: TransactionKind.sent,
        at: eat(2026, 11, 19),
      );
      final written = await rowsOn(sacco);
      expect(written, hasLength(2));
      for (final r in written) {
        expect(r.source, TransactionSource.manual);
        expect(await originOf(r.id), RowOrigin.savings);
      }

      final chumz = await account(
        'Chumz',
        AccountType.moneyMarket,
        product: 'chumz',
      );
      final interest = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: chumz,
              occurredAt: eat(2026, 11, 20),
              amountMinor: kes(12),
              direction: TransactionDirection.inflow,
              source: TransactionSource.manual,
            ),
          );
      expect(await originOf(interest), RowOrigin.savings);
    });

    test("a business's sale, its records and Close the day change through "
        'them', () async {
      final salesCategory = await ensureCategory(db, salesSeed);
      final sales = DriftSalesRepository(db);
      await sales.record(
        at: eat(2026, 11, 19, 10),
        parts: const [SalePart(SalePaymentMethod.cash, 45000)],
        salesCategoryId: salesCategory,
        cashAccountId: cash,
      );
      final records = DriftQuickRecordsRepository(db);
      final category = await ensureCategory(db, stockSeed);
      await records.bought(
        at: eat(2026, 11, 19, 11),
        amountMinor: kes(300),
        method: SalePaymentMethod.cash,
        categoryId: category,
        cashAccountId: cash,
      );
      await records.gotPaid(
        at: eat(2026, 11, 19),
        amountMinor: kes(200),
        method: SalePaymentMethod.cash,
        customer: 'Wanjiku',
        categoryId: await ensureCategory(db, customerPaymentsSeed),
        cashAccountId: cash,
      );
      await records.paidYourself(
        at: eat(2026, 11, 19, 13),
        amountMinor: kes(100),
        method: SalePaymentMethod.cash,
        categoryId: await ensureCategory(db, ownerPaySeed),
        cashAccountId: cash,
      );
      // Close the day's difference, as the business's Today books it.
      final difference = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: cash,
              occurredAt: eat(2026, 11, 19, 20),
              amountMinor: kes(50),
              direction: TransactionDirection.outflow,
              source: TransactionSource.manual,
              item: const Value('Close the day'),
              categoryOverrideId: Value(
                await ensureCategory(db, cashDifferenceSeed),
              ),
            ),
          );
      final written = await rowsOn(cash);
      expect(written, hasLength(5));
      for (final r in written) {
        expect(await originOf(r.id), RowOrigin.business, reason: '${r.id}');
      }
      expect(written.map((r) => r.id), contains(difference));
    });

    test('money between spaces, as each of its writers stores it, is not '
        "by hand; Personal's cash from Pay yourself is", () async {
      final held = await account('Held for Stall', AccountType.heldForSpace);
      final owners = await account('On your M-Pesa', AccountType.ownersAccount);
      final paidBy = await account('Paid by Stall', AccountType.paidBySpace);
      Future<int> written(int accountId, {String? link, String? space}) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: accountId,
              occurredAt: eat(2026, 11, 19),
              amountMinor: kes(700),
              direction: TransactionDirection.outflow,
              source: TransactionSource.manual,
              counterpartyName: const Value('Stall'),
              linkId: Value(link),
              linkedSpaceId: Value(space),
            ),
          );
      // Put money in that stays on M-Pesa, Pay yourself, switching, Settle
      // (money_repair) and the business's side of a restore all link both
      // sides; "Not tracked here" posts against Paid by.
      for (final id in [
        await written(held, link: 'putin:stall:1', space: 'stall'),
        await written(owners, link: 'pay:stall:2', space: 'personal'),
        await written(paidBy),
        await written(mpesa, link: 'settle:stall:3', space: 'stall'),
      ]) {
        expect(await originOf(id), RowOrigin.betweenSpaces);
      }
      // Pay yourself in cash writes Personal's side on its Cash, linked to
      // nothing: the person's own money in hand, theirs to change.
      final pay = await byHand(
        5000,
        name: 'Stall',
        direction: TransactionDirection.inflow,
      );
      expect(await originOf(pay), RowOrigin.byHand);
    });

    test("another member's row is by hand, unless the space keeps it to "
        'them', () async {
      final theirs = await byHand(400);
      expect(await originOf(theirs), RowOrigin.byHand);
      expect(
        await originOf(theirs, keptToOthers: true),
        RowOrigin.someoneElses,
      );
    });

    test(
      'messages, messages checked in Review and statements are read',
      () async {
        final ids = [
          await transactions.add(
            message(mpesa, eat(2026, 11, 6), 80, TransactionDirection.outflow),
          ),
          // Review stores what the person checked as a message.
          await transactions.add(
            message(
              mpesa,
              eat(2026, 11, 7),
              90,
              TransactionDirection.outflow,
              kind: TransactionKind.till,
            ),
          ),
        ];
        for (final id in ids) {
          expect(await originOf(id), RowOrigin.message);
        }
        final statement = await transactions.add(
          message(
            bank,
            eat(2026, 11, 8),
            60,
            TransactionDirection.outflow,
            source: TransactionSource.statement,
          ),
        );
        expect(await originOf(statement), RowOrigin.statement);
      },
    );
  });

  group('edit', () {
    test('saves the new amount, date, name and category; tags stay; a new '
        'name is predicted again, a chosen category stays', () async {
      final food = await ensureCategory(db, salesSeed);
      final id = await byHand(5000);
      final tags = DriftTagsRepository(db);
      await tags.tag(id, await tags.findOrCreate('market'));
      await (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
        const TransactionsCompanion(
          autoCategoryId: Value(1),
          autoCategorySource: Value(SuggestionSource.rules),
          autoCategoryConfidence: Value(0.9),
        ),
      );
      final before = (await row(id))!;

      expect(
        await edits.edit(
          id,
          changesOf(
            before,
            amount: 500,
            at: eat(2026, 11, 18),
            name: 'Mboga stall',
          ),
        ),
        isTrue,
      );
      final after = (await row(id))!;
      expect(after.amountMinor, kes(500));
      expect(after.occurredAt.isAtSameMomentAs(eat(2026, 11, 18)), isTrue);
      expect(after.counterpartyName, 'Mboga stall');
      expect(after.autoCategoryId, isNull);
      expect(after.autoCategorySource, isNull);
      expect((await tags.tagsOf(id)).map((t) => t.name), ['market']);

      await edits.edit(
        id,
        changesOf(after, categoryId: food, name: 'Mama Mboga'),
      );
      expect((await row(id))!.categoryOverrideId, food);
    });

    test('a new amount unmatches its own transfer; a new time that still '
        'fits matches it again', () async {
      final out = await byHand(1000);
      final into = await transactions.add(
        message(
          bank,
          eat(2026, 11, 19, 8, 20),
          1000,
          TransactionDirection.inflow,
          kind: TransactionKind.bank,
        ),
      );
      await transactions.setTransferAccount(out, bank);
      expect((await row(out))!.transferPairId, into);

      // Moved by ten minutes: matched again.
      await edits.edit(
        out,
        changesOf((await row(out))!, at: eat(2026, 11, 19, 8, 10)),
      );
      expect((await row(out))!.transferPairId, into);
      expect((await row(into))!.transferPairId, out);

      // Another amount: the bank's side is on its own, and is not declined.
      await edits.edit(out, changesOf((await row(out))!, amount: 3000));
      expect((await row(out))!.transferPairId, isNull);
      expect((await row(into))!.transferPairId, isNull);
      expect(await transactions.declinedTransfers(), isEmpty);
    });

    test("a SACCO's deposit follows the payment's new amount", () async {
      final sacco = await SaccoRepository(db).add(
        name: 'Mwangaza SACCO',
        currency: 'KES',
        paybill: '400 222',
        depositsMinor: 0,
        sharesMinor: 0,
        at: eat(2026, 11, 1, 9),
      );
      final id = await byHand(
        3000,
        name: 'Mwangaza SACCO',
        kind: TransactionKind.sent,
      );
      final mirror = (await rowsOn(sacco)).single;
      expect(mirror.amountMinor, kes(3000));

      await edits.edit(id, changesOf((await row(id))!, amount: 2500));
      expect((await rowsOn(sacco)).single.amountMinor, kes(2500));
      expect((await row(id))!.transferPairId, mirror.id);

      await edits.delete(id);
      expect(await rowsOn(sacco), isEmpty);
    });

    test('a loan lent from it takes its new amount and day; a family debt '
        'its new amount', () async {
      final links = DriftLoanLinksRepository(db);
      final out = await byHand(2000, name: 'Grace');
      final loanId = await links.lend(
        out,
        person: 'Grace',
        amountMinor: kes(2000),
        lentOn: CalendarDate(2026, 11, 19),
      );
      await edits.edit(
        out,
        changesOf((await row(out))!, amount: 2500, at: eat(2026, 11, 17)),
      );
      final loan = await (db.select(
        db.lentLoans,
      )..where((l) => l.id.equals(loanId))).getSingle();
      expect(loan.amountMinor, kes(2500));
      expect(CalendarDate.local(loan.lentOn), CalendarDate(2026, 11, 17));
      expect((await row(out))!.lentLoanId, loanId);

      final into = await byHand(
        800,
        name: 'Uncle Jo',
        direction: TransactionDirection.inflow,
      );
      await links.borrow(into);
      final debtId = (await row(into))!.debtId!;
      await edits.edit(into, changesOf((await row(into))!, amount: 900));
      final debt = await (db.select(
        db.debts,
      )..where((d) => d.id.equals(debtId))).getSingle();
      expect(debt.startingBalanceMinor, kes(900));
    });

    test('the journal posts reversals, never edits, and debits still equal '
        'credits', () async {
      final id = await byHand(5000);
      await transactions.add(
        message(mpesa, eat(2026, 11, 19, 9), 300, TransactionDirection.outflow),
      );
      await journal.sync();
      final first = await db.select(db.journalEntries).get();

      await edits.edit(id, changesOf((await row(id))!, amount: 500));
      expect(
        {for (final d in await db.select(db.journalDirty).get()) d.accountId},
        {cash},
      );
      await journal.sync();
      final after = await db.select(db.journalEntries).get();
      // Every entry posted before is still there, as it was.
      for (final e in first) {
        expect(after.where((a) => a.id == e.id).single, e);
      }
      expect(after.where((e) => e.reverses != null), isNotEmpty);
      expect(await journal.unbalanced(), isEmpty);

      final undo = (await edits.delete(id))!;
      await journal.sync();
      expect(await journal.unbalanced(), isEmpty);
      await edits.restore(undo);
      await journal.sync();
      expect(await journal.unbalanced(), isEmpty);
    });

    test("a closed month's frozen plan numbers stay as they were", () async {
      final id = await byHand(5000, at: eat(2026, 10, 12));
      final plan = DriftPlanRepository(db);
      final month = YearMonth(2026, 10);
      await plan.saveSnapshot(
        MonthSnapshot(
          month: month,
          frozenAt: eat(2026, 11, 1),
          categories: const [
            CategorySnapshot(
              categoryId: null,
              plannedMinor: 0,
              actualMinor: 500000,
            ),
          ],
          carriedArrears: const [],
        ),
      );
      await edits.edit(id, changesOf((await row(id))!, amount: 500));
      final frozen = await plan.snapshot(month);
      expect(frozen!.categories.single.actualMinor, 500000);
    });

    test('Firefly III is sent the change and the removal', () async {
      await db
          .into(db.appSettings)
          .insert(
            AppSettingsCompanion.insert(key: fireflySendingKey, value: 'true'),
          );
      final id = await byHand(5000);
      await db.delete(db.fireflyOutbox).go();
      await db
          .into(db.fireflySent)
          .insert(
            FireflySentCompanion.insert(
              transactionId: Value(id),
              externalId: '41',
              groups: '41',
              hash: 'made-up',
              sentAt: eat(2026, 11, 19),
            ),
          );
      await edits.edit(id, changesOf((await row(id))!, amount: 500));
      expect((await db.select(db.fireflyOutbox).get()).single.action, 'send');
      await edits.delete(id);
      expect((await db.select(db.fireflyOutbox).get()).single.action, 'delete');
    });
  });

  group('the side written on cash', () {
    Future<int> sentToCash() async {
      final typed = await byHand(800, accountId: bank, name: 'To cash');
      await transactions.setTransferAccount(typed, cash);
      return typed;
    }

    test('follows a new amount and time, and is written again the other '
        'way when it turns round', () async {
      final typed = await sentToCash();
      final side = (await rowsOn(cash)).single;
      expect((await row(typed))!.transferPairId, side.id);

      await edits.edit(
        typed,
        changesOf((await row(typed))!, amount: 900, at: eat(2026, 11, 19, 9)),
      );
      final followed = (await rowsOn(cash)).single;
      expect(followed.id, side.id);
      expect(followed.amountMinor, kes(900));
      expect(
        followed.occurredAt.isAtSameMomentAs(eat(2026, 11, 19, 9)),
        isTrue,
      );
      expect((await row(typed))!.transferPairId, side.id);

      await edits.edit(
        typed,
        changesOf((await row(typed))!, direction: TransactionDirection.inflow),
      );
      final turned = (await rowsOn(cash)).single;
      expect(turned.direction, TransactionDirection.outflow);
      expect(turned.amountMinor, kes(900));
      expect(turned.transferPairId, typed);
      expect((await row(typed))!.transferPairId, turned.id);

      await journal.sync();
      expect(await journal.unbalanced(), isEmpty);
    });

    test('goes with it on delete, and comes back with Undo', () async {
      final typed = await sentToCash();
      final deleted = (await edits.delete(typed))!;
      expect(await rowsOn(cash), isEmpty);

      expect(await edits.restore(deleted), isTrue);
      final side = (await rowsOn(cash)).single;
      expect(side.amountMinor, kes(800));
      expect(side.transferPairId, typed);
      expect((await row(typed))!.transferPairId, side.id);
    });
  });

  group('delete and Undo', () {
    test('takes its tags and leaves its own transfer on its own; Undo puts '
        'back the same id, tags and match', () async {
      final out = await byHand(1000);
      final into = await transactions.add(
        message(
          bank,
          eat(2026, 11, 19, 8, 20),
          1000,
          TransactionDirection.inflow,
        ),
      );
      await transactions.match(out, into);
      final tags = DriftTagsRepository(db);
      await tags.tag(out, await tags.findOrCreate('trip'));

      final deleted = (await edits.delete(out))!;
      expect(await row(out), isNull);
      expect((await row(into))!.transferPairId, isNull);
      expect(await db.select(db.transactionTags).get(), isEmpty);

      expect(await edits.restore(deleted), isTrue);
      final back = (await row(out))!;
      expect(back.amountMinor, kes(1000));
      expect(back.transferPairId, into);
      expect((await row(into))!.transferPairId, out);
      expect((await tags.tagsOf(out)).map((t) => t.name), ['trip']);
      // Twice changes nothing.
      expect(await edits.restore(deleted), isFalse);
    });

    test('takes back the loan lent from it, as Unlink does; Undo brings the '
        'loan back with what paid it', () async {
      final links = DriftLoanLinksRepository(db);
      final out = await byHand(2000, name: 'Grace');
      final loanId = await links.lend(
        out,
        person: 'Grace',
        amountMinor: kes(2000),
        lentOn: CalendarDate(2026, 11, 19),
      );
      final back = await byHand(
        500,
        name: 'Grace',
        at: eat(2026, 11, 25),
        direction: TransactionDirection.inflow,
      );
      expect(await links.paidBack(back), isTrue);

      final deleted = (await edits.delete(out))!;
      expect(await db.select(db.lentLoans).get(), isEmpty);
      expect((await row(back))!.lentLoanId, isNull);

      await edits.restore(deleted);
      expect((await db.select(db.lentLoans).get()).single.id, loanId);
      expect((await row(out))!.lentLoanId, loanId);
      expect((await row(back))!.lentLoanId, loanId);
    });
  });

  group('hide from totals', () {
    Future<int?> held(BookAccount account) async {
      await journal.sync();
      return (await journal.balances())[(account, 'KES')];
    }

    test("keeps the account's balance and its message; the journal posts "
        'it to Left out of totals; totals leave it; reading again and the '
        'next scan leave it alone', () async {
      final read = message(
        mpesa,
        eat(2026, 11, 18, 20, 15),
        3200,
        TransactionDirection.outflow,
        kind: TransactionKind.till,
        name: 'KAHAWA CORNER CAFE',
      );
      await transactions.addNew([read]);
      final cafe = (await rowsOn(mpesa)).single;
      final before = await held(BookAccount.money(mpesa));

      await edits.setHidden(cafe.id, hidden: true);
      expect(await held(BookAccount.money(mpesa)), before);
      // Money out of the person's equity, as a correction down would be.
      expect(await held(BookAccount.leftOutOfTotals), -kes(3200));
      expect(await journal.unbalanced(), isEmpty);
      final entries = await transactions.ledgerEntries(
        from: eat(2026, 11, 1),
        to: eat(2026, 12, 1),
      );
      final totals = LedgerTotals.of(
        entries,
        from: eat(2026, 11, 1),
        to: eat(2026, 12, 1),
      );
      expect(totals.spendingMinor, 0);
      expect(roleOf(entries.single), LedgerRole.leftOut);

      final hash = cafe.messageHash!;
      expect((await row(cafe.id))!.messageHash, hash);
      final stored = await MessageReadsRepository(db).stored({hash});
      expect(stored[hash]!.single.touched, isTrue);
      expect(await transactions.addNew([read]), 0);
      expect(await rowsOn(mpesa), hasLength(1));

      await edits.setHidden(cafe.id, hidden: false);
      expect(await held(BookAccount.leftOutOfTotals) ?? 0, 0);
      expect(await held(BookAccount.money(mpesa)), before);
      expect(await journal.unbalanced(), isEmpty);
    });

    test(
      'only a read row in a total, linked to nothing, can be hidden',
      () async {
        Future<bool> hideable(int id) async {
          final (row, facts, role) = (await edits.factsOf(id))!;
          return canHideFromTotals(
            rowOrigin(facts),
            role,
            linked:
                row.lentLoanId != null ||
                row.debtId != null ||
                row.goalId != null,
          );
        }

        final spent = await transactions.add(
          message(mpesa, eat(2026, 11, 6), 80, TransactionDirection.outflow),
        );
        expect(await hideable(spent), isTrue);
        expect(await hideable(await byHand(500)), isFalse);

        final out = await transactions.add(
          message(mpesa, eat(2026, 11, 7), 900, TransactionDirection.outflow),
        );
        final into = await transactions.add(
          message(
            bank,
            eat(2026, 11, 7, 12, 5),
            900,
            TransactionDirection.inflow,
            kind: TransactionKind.bank,
          ),
        );
        await transactions.match(out, into);
        expect(await hideable(out), isFalse);

        final lent = await transactions.add(
          message(mpesa, eat(2026, 11, 8), 700, TransactionDirection.outflow),
        );
        await DriftLoanLinksRepository(db).lend(
          lent,
          person: 'Grace',
          amountMinor: kes(700),
          lentOn: CalendarDate(2026, 11, 8),
        );
        expect(await hideable(lent), isFalse);

        final fuliza = await transactions.add(
          message(
            mpesa,
            eat(2026, 11, 9),
            300,
            TransactionDirection.outflow,
            kind: TransactionKind.fulizaRepayment,
          ),
        );
        expect(await hideable(fuliza), isFalse);
      },
    );

    test('exports keep it, marked', () async {
      final id = await transactions.add(
        message(mpesa, eat(2026, 11, 6), 80, TransactionDirection.outflow),
      );
      await edits.setHidden(id, hidden: true);
      final exported = await DriftExportRepository(db).transactions();
      final table = transactionsTable(exported);
      final column = table.columns.indexOf('Hidden from totals');
      expect(table.rows.single[column], 'Yes');
    });
  });

  group('Recently deleted', () {
    test('keeps a deletion 30 days and puts back the same id, tags and '
        'loan; what is older goes', () async {
      var now = eat(2026, 11, 19, 10);
      final kept = TransactionEdits(db, transactions, clock: () => now);
      final id = await byHand(2000, name: 'Grace');
      final tags = DriftTagsRepository(db);
      await tags.tag(id, await tags.findOrCreate('family'));
      final loanId = await DriftLoanLinksRepository(db).lend(
        id,
        person: 'Grace',
        amountMinor: kes(2000),
        lentOn: CalendarDate(2026, 11, 19),
      );

      await kept.delete(id);
      final list = await kept.watchDeleted().first;
      expect(list.single.deleted.row.id, id);
      expect(
        list.single.goesAt.isAtSameMomentAs(eat(2026, 12, 19, 10)),
        isTrue,
      );

      expect(await kept.restoreDeleted(id), isTrue);
      expect((await row(id))!.lentLoanId, loanId);
      expect((await tags.tagsOf(id)).map((t) => t.name), ['family']);
      expect(await kept.watchDeleted().first, isEmpty);

      // Undo after a delete takes it off the list too.
      final undo = (await kept.delete(id))!;
      await kept.restore(undo);
      expect(await kept.watchDeleted().first, isEmpty);

      await kept.delete(id);
      now = eat(2026, 12, 19, 9);
      expect(await kept.forgetOld(), 0);
      now = eat(2026, 12, 19, 11);
      expect(await kept.forgetOld(), 1);
      expect(await kept.restoreDeleted(id), isFalse);
    });

    test('what it keeps reads back whole', () async {
      final id = await byHand(
        800,
        name: 'Uncle Jo',
        direction: TransactionDirection.inflow,
      );
      await DriftLoanLinksRepository(db).borrow(id);
      final deleted = (await edits.delete(id))!;
      final again = DeletedTransaction.fromJson(
        (jsonDecode(jsonEncode(deleted.toJson())) as Map)
            .cast<String, Object?>(),
      );
      expect(again.row, deleted.row);
      expect(again.debt, deleted.debt);
      expect(again.paidDebt, deleted.paidDebt);
      expect(await edits.restore(again), isTrue);
      expect((await row(id))!.debtId, deleted.debt!.id);
    });
  });
}
