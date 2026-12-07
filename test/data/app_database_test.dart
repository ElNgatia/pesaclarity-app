import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/connection.dart';
import 'package:pesaclarity/src/data/database/database_key_store.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/institutions_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/books.dart';
import 'package:pesaclarity/src/domain/categories/default_categories.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_role.dart';
import 'package:pesaclarity/src/domain/ledger/own_transfers.dart';
import 'package:sqlite3/sqlite3.dart';

import '../helpers/balance_oracle.dart';

void main() {
  group('SQLCipher', () {
    test('the bundled SQLite build is SQLCipher', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      expect(db.select('PRAGMA cipher_version'), isNotEmpty);
    });

    test('applyCipherKey accepts a generated key', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      applyCipherKey(db, generateDatabaseKey());
      db.execute('CREATE TABLE t (x INTEGER)');
    });

    test('applyCipherKey rejects malformed keys', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.close);
      expect(() => applyCipherKey(db, "abc'; DROP"), throwsArgumentError);
    });

    test('generated keys are 256-bit hex and differ', () {
      final a = generateDatabaseKey();
      expect(a, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(generateDatabaseKey(), isNot(a));
    });
  });

  group('repositories', () {
    late AppDatabase db;

    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    test('stores money as integer minor units and finds by receipt', () async {
      final accounts = DriftAccountsRepository(db);
      final transactions = DriftTransactionsRepository(db);

      final accountId = await accounts.add(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 10),
        ),
      );
      await transactions.add(
        TransactionsCompanion.insert(
          accountId: accountId,
          occurredAt: DateTime.utc(2026, 10, 3, 9, 30),
          amountMinor: 120050,
          direction: TransactionDirection.outflow,
          source: TransactionSource.sms,
          receiptNo: const Value('TEST000001'),
        ),
      );

      final found = await transactions.findByReceipt(accountId, 'TEST000001');
      expect(found, isNotNull);
      expect(found!.amountMinor, 120050);
      expect(found.currency, 'KES');
      expect(await transactions.findByReceipt(accountId, 'MISSING'), isNull);

      final recent = await transactions.watchRecent().first;
      expect(recent, hasLength(1));
      expect((await accounts.watchAll().first).single.name, 'M-Pesa');
    });

    test('enforces foreign keys', () async {
      await expectLater(
        DriftTransactionsRepository(db).add(
          TransactionsCompanion.insert(
            accountId: 999,
            occurredAt: DateTime.utc(2026, 10),
            amountMinor: 100,
            direction: TransactionDirection.inflow,
            source: TransactionSource.manual,
          ),
        ),
        throwsA(isA<SqliteException>()),
      );
    });

    test(
      'reads ledger entries with resolved categories and stores pairs',
      () async {
        final accounts = DriftAccountsRepository(db);
        final transactions = DriftTransactionsRepository(db);
        final bank = await accounts.add(
          AccountsCompanion.insert(
            name: 'Bank',
            type: AccountType.bank,
            openingDate: DateTime.utc(2026, 10),
          ),
        );
        final mpesa = await accounts.add(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026, 10),
          ),
        );
        final food = await db
            .into(db.categories)
            .insert(
              CategoriesCompanion.insert(
                name: 'Food',
                type: CategoryType.expense,
                isDailySpending: const Value(true),
              ),
            );
        final shop = await db
            .into(db.payees)
            .insert(
              PayeesCompanion.insert(
                displayName: 'Test Grocer',
                defaultCategoryId: Value(food),
              ),
            );

        Future<int> add(
          int account,
          DateTime at,
          int amount,
          TransactionDirection direction,
          TransactionKind kind, {
          int? payeeId,
        }) => transactions.add(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: at,
            amountMinor: amount,
            direction: direction,
            kind: Value(kind),
            payeeId: Value(payeeId),
            source: TransactionSource.sms,
          ),
        );

        final out = await add(
          bank,
          DateTime.utc(2026, 10, 5, 6),
          500000,
          TransactionDirection.outflow,
          TransactionKind.bank,
        );
        final into = await add(
          mpesa,
          DateTime.utc(2026, 10, 5, 6, 3),
          500000,
          TransactionDirection.inflow,
          TransactionKind.received,
        );
        final groceries = await add(
          mpesa,
          DateTime.utc(2026, 10, 5, 9),
          84000,
          TransactionDirection.outflow,
          TransactionKind.till,
          payeeId: shop,
        );
        await add(
          mpesa,
          DateTime.utc(2026, 11, 2),
          100,
          TransactionDirection.outflow,
          TransactionKind.airtime,
        );

        final from = DateTime.utc(2026, 9, 30, 21);
        final to = DateTime.utc(2026, 10, 31, 21);
        final entries = await transactions.ledgerEntries(from: from, to: to);
        expect(entries.map((e) => e.id), [out, into, groceries]);
        final grocery = entries.last;
        expect(grocery.categoryId, food);
        expect(grocery.categoryType, CategoryType.expense);
        expect(grocery.isDailySpending, isTrue);
        expect(roleOf(entries[1]), LedgerRole.awaitingPayee);

        await transactions.saveTransferPairs(findOwnTransfers(entries));
        final linked = await transactions.ledgerEntries(from: from, to: to);
        expect(linked[0].transferPairId, into);
        expect(linked[1].transferPairId, out);
        expect(roleOf(linked[1]), LedgerRole.ownTransfer);
      },
    );
  });

  group('migrations', () {
    late File file;

    setUp(() async {
      final dir = await Directory.systemTemp.createTemp(
        'pesaclarity_migration',
      );
      addTearDown(() => dir.delete(recursive: true));
      file = File('${dir.path}/old.sqlite');
    });

    Future<Map<String, bool>> columns(AppDatabase db, String table) => db
        .customSelect('PRAGMA table_info($table)')
        .map(
          (row) =>
              MapEntry(row.read<String>('name'), row.read<int>('notnull') == 1),
        )
        .get()
        .then(Map.fromEntries);

    /// Builds the current schema, then takes it back to version 11, before
    /// Fuliza and snacks had their own categories.
    Future<AppDatabase> version11() async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement(
        "DELETE FROM categories WHERE key IN ('fuliza_repayment', 'snacks')",
      );
      await old.customStatement(
        "UPDATE categories SET name = 'Loan and Fuliza repayment' "
        "WHERE key = 'loan_repayment'",
      );
      await old.customStatement('PRAGMA user_version = 11');
      return old;
    }

    /// Takes the schema back to version 10, before subscriptions.
    Future<AppDatabase> version10() async {
      final old = await version11();
      await old.customStatement('DROP TABLE subscriptions');
      await old.customStatement('PRAGMA user_version = 10');
      return old;
    }

    /// Takes the schema back to version 9, before the categoriser's
    /// corrections and confirmations.
    Future<AppDatabase> version9() async {
      final old = await version10();
      await old.customStatement('DROP TABLE category_confirmations');
      await old.customStatement('DROP TABLE category_corrections');
      await old.customStatement('PRAGMA user_version = 9');
      return old;
    }

    /// Takes the schema back to version 8, before goals and lending.
    Future<AppDatabase> version8() async {
      final old = await version9();
      await old.customStatement('DROP TABLE loan_payments');
      await old.customStatement('DROP TABLE lent_loans');
      await old.customStatement('ALTER TABLE goals DROP COLUMN saved_minor');
      await old.customStatement('PRAGMA user_version = 8');
      return old;
    }

    /// Takes the schema back to version 7, before statement import records.
    Future<AppDatabase> version7() async {
      final old = await version8();
      for (final column in [
        'institution_id',
        'opening_balance_minor',
        'transaction_count',
        'added_count',
        'duplicate_count',
        'unread_count',
        'result',
      ]) {
        await old.customStatement('ALTER TABLE imports DROP COLUMN $column');
      }
      await old.customStatement('PRAGMA user_version = 7');
      return old;
    }

    /// Takes the schema back to version 6, before SMS capture.
    Future<AppDatabase> version6() async {
      final old = await version7();
      await old.customStatement('DROP TABLE review_items');
      await old.customStatement('DROP INDEX accounts_institution');
      await old.customStatement(
        'ALTER TABLE accounts DROP COLUMN institution_id',
      );
      await old.customStatement('DROP INDEX transactions_dedupe');
      for (final column in [
        'counterparty_name',
        'dedupe_key',
        'balance_after_minor',
      ]) {
        await old.customStatement(
          'ALTER TABLE transactions DROP COLUMN $column',
        );
      }
      await old.customStatement('PRAGMA user_version = 6');
      return old;
    }

    /// Takes the schema back to version 5, before the debt planner.
    Future<AppDatabase> version5() async {
      final old = await version6();
      await old.customStatement('DROP TABLE debt_instalments');
      await old.customStatement('DROP TABLE debts');
      await old.customStatement(
        'CREATE TABLE debts ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'lender TEXT NOT NULL, type TEXT NOT NULL, '
        "currency TEXT NOT NULL DEFAULT 'KES', "
        'starting_balance_minor INTEGER NOT NULL, '
        'annual_rate_basis_points INTEGER NULL, '
        'minimum_payment_minor INTEGER NOT NULL DEFAULT 0, '
        'planned_payment_minor INTEGER NULL, '
        'is_formal INTEGER NOT NULL DEFAULT 1)',
      );
      await old.customStatement('PRAGMA user_version = 5');
      return old;
    }

    /// Takes the schema back to version 4, before the My accounts tables.
    Future<AppDatabase> version4() async {
      final old = await version5();
      await old.customStatement('DROP TABLE selected_institutions');
      // The Firefly III triggers (version 42) read the settings table.
      for (final kind in ['insert', 'update', 'delete']) {
        await old.customStatement(
          'DROP TRIGGER firefly_outbox_transaction_$kind',
        );
      }
      // So are the shared-space triggers (version 48), which read
      // columns the earlier steps drop.
      for (final table in [
        'accounts',
        'categories',
        'transactions',
        'budget_items',
      ]) {
        for (final kind in ['uid_insert', 'insert', 'update', 'delete']) {
          await old.customStatement('DROP TRIGGER ${table}_share_$kind');
        }
      }
      await old.customStatement('DROP TABLE app_settings');
      await old.customStatement('PRAGMA user_version = 4');
      return old;
    }

    /// Takes the schema back to version 3, before categories were seeded.
    Future<AppDatabase> version3() async {
      final old = await version4();
      await old.customStatement('DELETE FROM categories');
      await old.customStatement('DROP INDEX categories_key');
      await old.customStatement('ALTER TABLE categories DROP COLUMN key');
      await old.customStatement('DROP INDEX transactions_counterparty');
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN counterparty_kind',
      );
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN counterparty_value',
      );
      await old.customStatement('DROP TABLE payee_identifiers');
      await old.customStatement('DROP TABLE payees');
      await old.customStatement(
        'CREATE TABLE payees ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'display_name TEXT NOT NULL, '
        'default_category_id INTEGER NULL REFERENCES categories (id), '
        'leak_type TEXT NULL)',
      );
      await old.customStatement(
        'CREATE TABLE payee_identifiers ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'payee_id INTEGER NOT NULL REFERENCES payees (id) ON DELETE CASCADE, '
        'kind TEXT NOT NULL, value TEXT NOT NULL, UNIQUE (kind, value))',
      );
      await old.customStatement('PRAGMA user_version = 3');
      return old;
    }

    Future<int> userVersion(AppDatabase db) => db
        .customSelect('PRAGMA user_version')
        .map((row) => row.read<int>('user_version'))
        .getSingle();

    Future<List<String>> tableNames(AppDatabase db) => db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'table'")
        .map((row) => row.read<String>('name'))
        .get();

    test('migrates a version 1 database to the current schema', () async {
      final old = await version3();
      await old.customStatement('ALTER TABLE transactions DROP COLUMN kind');
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN fee_minor',
      );
      await old.customStatement('DROP TABLE budget_snapshots');
      await old.customStatement(
        'CREATE TABLE budget_snapshots ('
        'id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
        'month INTEGER NOT NULL, '
        'category_id INTEGER NOT NULL REFERENCES categories (id), '
        'planned_minor INTEGER NOT NULL, actual_minor INTEGER NOT NULL, '
        'frozen_at INTEGER NOT NULL, UNIQUE (month, category_id))',
      );
      await old.customStatement(
        'INSERT INTO categories (id, name, type, is_daily_spending) '
        "VALUES (1, 'Rent', 'expense', 0)",
      );
      await old.customStatement(
        'INSERT INTO budget_snapshots '
        '(month, category_id, planned_minor, actual_minor, frozen_at) '
        'VALUES (202609, 1, 100, 90, 0)',
      );
      await old.customStatement('PRAGMA user_version = 1');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(
        (await columns(db, 'transactions')).keys,
        containsAll(['kind', 'fee_minor']),
      );
      expect((await columns(db, 'budget_snapshots'))['category_id'], isFalse);
      final kept = await db.select(db.budgetSnapshots).getSingle();
      expect(kept.plannedMinor, 100);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        await tableNames(db),
        containsAll([
          'selected_institutions',
          'app_settings',
          'debt_instalments',
          'review_items',
        ]),
      );
      expect((await columns(db, 'debts')).keys, contains('balance_minor'));
    });

    test('migrates a version 3 database: payees, keys and seeds', () async {
      final old = await version3();
      await old.customStatement(
        'INSERT INTO categories (id, name, type, is_daily_spending) '
        "VALUES (1, 'groceries  and Household', 'expense', 1)",
      );
      await old.customStatement(
        'INSERT INTO payees (id, display_name, default_category_id, leak_type) '
        "VALUES (1, 'Test Grocer', 1, NULL), (2, 'Test Friend', NULL, 'friends')",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(
        (await columns(db, 'transactions')).keys,
        containsAll(['counterparty_kind', 'counterparty_value']),
      );
      expect((await columns(db, 'payees'))['leak_type'], isTrue);

      final payees = await (db.select(
        db.payees,
      )..orderBy([(p) => OrderingTerm(expression: p.id)])).get();
      expect(payees.map((p) => p.leakType), [LeakType.none, LeakType.friends]);
      expect(payees.first.defaultCategoryId, 1);

      final categories = await db.select(db.categories).get();
      expect(categories, hasLength(defaultCategories.length));
      final mine = categories.singleWhere((c) => c.id == 1);
      expect(mine.key, isNull);
      expect(categories.where((c) => c.key == 'groceries'), isEmpty);
      expect(
        categories.where((c) => c.key == 'salary').single.type,
        CategoryType.income,
      );
    });

    test('migrates a version 4 database: My accounts tables', () async {
      final old = await version4();
      final groceries = await (old.select(
        old.categories,
      )..where((c) => c.key.equals('groceries'))).getSingle();
      await old.customStatement(
        'INSERT INTO payees (id, display_name, default_category_id, leak_type) '
        "VALUES (1, 'Test Grocer', ${groceries.id}, 'none')",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);

      final institutions = DriftInstitutionsRepository(db);
      await institutions.setSelected('mpesa', selected: true);
      await DriftOnboardingRepository(db).markComplete();
      expect(await institutions.selectedIds(), {'mpesa'});
      expect(await DriftOnboardingRepository(db).isComplete(), isTrue);

      final payee = await db.select(db.payees).getSingle();
      expect(payee.displayName, 'Test Grocer');
      expect(payee.defaultCategoryId, groceries.id);
      // Nothing lost; the categories added since come in on the way.
      expect(
        await db.select(db.categories).get(),
        hasLength(defaultCategories.length),
      );
    });

    test('migrates a version 5 database: the debt planner', () async {
      final old = await version5();
      await old.customStatement(
        'INSERT INTO debts (id, lender, type, starting_balance_minor) '
        "VALUES (1, 'Test Bank', 'bankLoan', 50000)",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        (await columns(db, 'debts')).keys,
        containsAll([
          'balance_minor',
          'balance_as_of',
          'payee_id',
          'custom_order',
        ]),
      );
      expect(
        (await columns(db, 'debt_instalments')).keys,
        contains('due_date'),
      );
      expect(await tableNames(db), contains('review_items'));
      final kept = await db.select(db.debts).getSingle();
      expect(kept.startingBalanceMinor, 50000);
      expect(kept.balanceMinor, isNull);
    });

    test('migrates a version 6 database: SMS capture', () async {
      final old = await version6();
      await old.customStatement(
        'INSERT INTO accounts (id, name, type, currency, opening_balance_minor, '
        "opening_date) VALUES (1, 'Cash', 'cash', 'KES', 0, 0)",
      );
      await old.customStatement(
        'INSERT INTO transactions (account_id, occurred_at, amount_minor, '
        "direction, fee_minor, currency, source) VALUES (1, 0, 5000, 'outflow', "
        "0, 'KES', 'manual')",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await tableNames(db), contains('review_items'));
      expect(
        (await columns(db, 'transactions')).keys,
        containsAll(['counterparty_name', 'dedupe_key', 'balance_after_minor']),
      );

      final kept = await db.select(db.transactions).getSingle();
      expect(kept.amountMinor, 5000);
      expect(kept.dedupeKey, isNull);

      final accounts = DriftAccountsRepository(db);
      Future<int> mpesa() => accounts.accountForInstitution(
        'mpesa',
        name: 'M-Pesa',
        type: AccountType.mpesa,
        openingDate: DateTime.utc(2026, 10),
        currency: 'KES',
      );
      final mpesaId = await mpesa();
      expect(mpesaId, isNot(1));
      expect(await mpesa(), mpesaId);

      final transactions = DriftTransactionsRepository(db);
      TransactionsCompanion sms() => TransactionsCompanion.insert(
        accountId: mpesaId,
        occurredAt: DateTime.utc(2026, 10, 3),
        amountMinor: 100,
        direction: TransactionDirection.outflow,
        source: TransactionSource.sms,
        dedupeKey: const Value('TEST000001|100|2026-10-03T00:00Z'),
      );
      expect(await transactions.addNew([sms(), sms()]), 1);
      await expectLater(
        db.into(db.transactions).insert(sms()),
        throwsA(isA<SqliteException>()),
        reason: 'the dedupe index is unique per account',
      );
    });

    test('migrates a version 11 database: Fuliza and snacks apart', () async {
      final old = await version11();
      await old.customStatement(
        'INSERT INTO accounts (id, name, type, currency, opening_balance_minor, '
        "opening_date) VALUES (1, 'M-Pesa', 'mpesa', 'KES', 0, 0)",
      );
      for (final (id, kind) in [(1, 'fulizaRepayment'), (2, 'paybill')]) {
        await old.customStatement(
          'INSERT INTO transactions (id, account_id, occurred_at, amount_minor, '
          'direction, kind, currency, source, category_override_id) '
          "VALUES ($id, 1, 0, 100, 'outflow', '$kind', 'KES', 'manual', "
          "(SELECT id FROM categories WHERE key = 'loan_repayment'))",
        );
      }
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final byKey = {
        for (final c in await db.select(db.categories).get())
          if (c.key != null) c.key!: c,
      };
      expect(byKey['loan_repayment']!.name, 'Loan repayment');
      expect(byKey['fuliza_repayment']!.name, 'Fuliza repayment');
      expect(byKey['snacks']!.isDailySpending, isTrue);
      final rows = await (db.select(
        db.transactions,
      )..orderBy([(t) => OrderingTerm(expression: t.id)])).get();
      expect(rows.map((r) => r.categoryOverrideId), [
        byKey['fuliza_repayment']!.id,
        byKey['loan_repayment']!.id,
      ]);
    });

    test('a loan category the person renamed keeps its name', () async {
      final old = await version11();
      await old.customStatement(
        "UPDATE categories SET name = 'Madeni' WHERE key = 'loan_repayment'",
      );
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      final loan = await (db.select(
        db.categories,
      )..where((c) => c.key.equals('loan_repayment'))).getSingle();
      expect(loan.name, 'Madeni');
    });

    test('migrates a version 14 database: income categories v3', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement(
        'DELETE FROM categories WHERE key IN '
        "('support_received', 'allowance_bursary', 'gifts_received')",
      );
      await old.customStatement('PRAGMA user_version = 14');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final income = {
        for (final c in await (db.select(
          db.categories,
        )..where((c) => c.type.equalsValue(CategoryType.income))).get())
          c.key,
      };
      expect(
        income,
        containsAll([
          'salary',
          'money_received',
          'support_received',
          'allowance_bursary',
          'gifts_received',
        ]),
      );
    });

    test('migrates a version 15 database: payees that ask', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('ALTER TABLE payees DROP COLUMN ask_purpose');
      await old.customStatement(
        "INSERT INTO payees (id, display_name) VALUES (1, 'Test Payee')",
      );
      await old.customStatement('PRAGMA user_version = 15');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final payee = await db.select(db.payees).getSingle();
      expect(payee.askPurpose, isFalse);
    });

    test('migrates a version 16 database: plain English names', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement(
        "UPDATE categories SET name = 'Church, giving and harambee' "
        "WHERE key = 'giving'",
      );
      await old.customStatement('PRAGMA user_version = 16');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final giving = await (db.select(
        db.categories,
      )..where((c) => c.key.equals('giving'))).getSingle();
      expect(giving.name, 'Church, giving and fundraisers');
    });

    test('migrates a version 36 database: readers on each transaction and '
        'messages set aside', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 11),
            ),
          );
      await old
          .into(old.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 2),
              amountMinor: 150000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.sms,
              messageHash: const Value('sent'),
            ),
          );
      await old.customStatement('DROP TABLE set_aside_messages');
      await old.customStatement('DROP INDEX transactions_message');
      await old.customStatement('ALTER TABLE transactions DROP COLUMN read_by');
      await old.customStatement('PRAGMA user_version = 36');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final row = await db.select(db.transactions).getSingle();
      expect(row.messageHash, 'sent');
      expect(row.readBy, isNull);
      expect(await db.select(db.setAsideMessages).get(), isEmpty);
      final indexes = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
          .map((r) => r.read<String>('name'))
          .get();
      expect(indexes, contains('transactions_message'));
    });

    test('the version 37 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 36');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
    });

    test('migrates a version 37 database: transactions by date', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP INDEX transactions_occurred_at');
      await old.customStatement('PRAGMA user_version = 37');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final plan = await db
          .customSelect(
            'EXPLAIN QUERY PLAN SELECT id FROM transactions '
            'WHERE occurred_at >= 0 AND occurred_at < 1',
          )
          .map((r) => r.read<String>('detail'))
          .get();
      expect(plan.join(' '), contains('transactions_occurred_at'));
    });

    test('the version 38 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 37');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
    });

    test('migrates a version 39 database: when a loan is next due', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'Test Bank',
              type: AccountType.bank,
              openingDate: DateTime.utc(2026),
            ),
          );
      await old
          .into(old.debts)
          .insert(
            DebtsCompanion.insert(
              lender: 'Test Loan',
              type: DebtType.bankLoan,
              startingBalanceMinor: 100000,
            ),
          );
      for (final column in [
        'next_due_day',
        'next_due_set_at',
        'next_due_transaction_id',
      ]) {
        await old.customStatement('ALTER TABLE debts DROP COLUMN $column');
      }
      await old.customStatement('PRAGMA user_version = 39');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final debtColumns = await columns(db, 'debts');
      for (final column in [
        'next_due_day',
        'next_due_set_at',
        'next_due_transaction_id',
      ]) {
        expect(debtColumns[column], isFalse, reason: column);
      }
      final [debt] = await db.select(db.debts).get();
      expect(debt.lender, 'Test Loan');
      expect(debt.nextDueDay, isNull);

      // The new link follows its transaction away.
      final tx = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 20),
              amountMinor: 250000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.sms,
            ),
          );
      await db
          .update(db.debts)
          .write(
            DebtsCompanion(
              nextDueDay: const Value(20261205),
              nextDueTransactionId: Value(tx),
            ),
          );
      await (db.delete(db.transactions)..where((t) => t.id.equals(tx))).go();
      final [after] = await db.select(db.debts).get();
      expect(after.nextDueDay, 20261205);
      expect(after.nextDueTransactionId, isNull);
    });

    test('the version 40 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 39');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await columns(db, 'debts'), contains('next_due_day'));
    });

    /// Takes the current schema in [old] back to version 43, before the
    /// other side's code.
    Future<void> toVersion43(AppDatabase old) async {
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN linked_receipt_no',
      );
      await old.customStatement('PRAGMA user_version = 43');
    }

    test('migrates a version 46 database: SACCO accounts and Sacco loans '
        'become one SACCO each, once', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE sacco_details');
      for (final column in ['hidden', 'counts_on_hand']) {
        await old.customStatement('ALTER TABLE accounts DROP COLUMN $column');
      }
      await old.customStatement(
        'INSERT INTO accounts (name, type, currency, opening_balance_minor, '
        "opening_date) VALUES ('Mwangaza Sacco', 'sacco', 'KES', 0, 0)",
      );
      await old.customStatement(
        'INSERT INTO debts (lender, type, currency, starting_balance_minor, '
        "is_formal) VALUES ('Mwangaza SACCO loan', 'saccoLoan', 'KES', "
        '100, 1)',
      );
      await old.customStatement('PRAGMA user_version = 46');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      final details = await db.select(db.saccoDetails).get();
      expect(details.single.loanDebtId, isNotNull);
      expect(await columns(db, 'accounts'), contains('hidden'));
      await db.customStatement('PRAGMA user_version = 46');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      expect(await again.select(again.saccoDetails).get(), hasLength(1));
      expect(await again.select(again.accounts).get(), hasLength(1));
    });

    /// Takes the current schema in [old] back to version 45, before money
    /// lent from a transaction.
    Future<void> toVersion45(AppDatabase old) async {
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN lent_loan_id',
      );
      await old.customStatement('PRAGMA user_version = 45');
    }

    test('migrates a version 45 database: money lent from a transaction, '
        'and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await toVersion45(old);
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await columns(db, 'transactions'))['lent_loan_id'], isFalse);
      await db.customStatement('PRAGMA user_version = 45');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 59 database: split payments, remembered '
        'splits and bill parts, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      for (final table in ['transaction_parts', 'split_rules', 'bill_parts']) {
        await old.customStatement('DROP TABLE $table');
      }
      await old.customStatement('PRAGMA user_version = 59');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.transactionParts).get(), isEmpty);
      expect(await db.select(db.splitRules).get(), isEmpty);
      expect(await db.select(db.billParts).get(), isEmpty);
      await db.customStatement('PRAGMA user_version = 59');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      expect(await again.select(again.transactionParts).get(), isEmpty);
    });

    test('migrates a version 61 database: an opening nobody knows becomes '
        'null, never 0, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      Future<int> account(String name, AccountType type, int opening) => old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: name,
              type: type,
              openingDate: DateTime.utc(2026),
              openingBalanceMinor: Value(opening),
            ),
          );
      final bank = await account('Test Bank', AccountType.bank, 0);
      final told = await account('Told Bank', AccountType.bank, 0);
      final typed = await account('Typed Bank', AccountType.bank, 500000);
      final other = await account('Test Wallet', AccountType.other, 0);
      final mpesa = await account('M-Pesa', AccountType.mpesa, 0);
      final cash = await account('Cash', AccountType.cash, 0);
      for (final (id, balance) in [(bank, null), (told, 120000)]) {
        await old
            .into(old.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: id,
                occurredAt: DateTime.utc(2026, 12, 3),
                amountMinor: 1000,
                direction: TransactionDirection.outflow,
                source: TransactionSource.sms,
                balanceAfterMinor: Value(balance),
              ),
            );
      }
      await old.customStatement('PRAGMA user_version = 61');
      await old.close();

      Future<void> expectMigrated(AppDatabase db) async {
        final rows = {
          for (final a in await db.select(db.accounts).get()) a.id: a,
        };
        expect(rows[bank]!.openingBalanceMinor, isNull);
        expect(rows[bank]!.openingBalanceSource, BalanceSource.unknown);
        expect(rows[other]!.openingBalanceMinor, isNull);
        expect(rows[told]!.openingBalanceMinor, 0);
        expect(rows[told]!.openingBalanceSource, isNull);
        expect(rows[typed]!.openingBalanceMinor, 500000);
        expect(rows[typed]!.openingBalanceSource, BalanceSource.userSet);
        expect(rows[mpesa]!.openingBalanceMinor, 0);
        expect(rows[cash]!.openingBalanceMinor, 0);
        expect(await db.select(db.transactions).get(), hasLength(2));
      }

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      await expectMigrated(db);
      await db.customStatement('PRAGMA user_version = 61');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      await expectMigrated(again);
      // An unknown opening can be stored again.
      final added = await again
          .into(again.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'New Bank',
              type: AccountType.bank,
              openingDate: DateTime.utc(2026),
              openingBalanceMinor: const Value(null),
            ),
          );
      final row = await (again.select(
        again.accounts,
      )..where((a) => a.id.equals(added))).getSingle();
      expect(row.openingBalanceMinor, isNull);
    });

    test('migrates a version 60 database: split payments are posted '
        'again, part by part, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      final paid = await old
          .into(old.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 12, 3),
              amountMinor: 3000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.manual,
            ),
          );
      for (final (i, amount) in [(0, 2000), (1, 1000)]) {
        await old
            .into(old.transactionParts)
            .insert(
              TransactionPartsCompanion.insert(
                transactionId: paid,
                position: i,
                amountMinor: amount,
              ),
            );
      }
      await old.delete(old.journalDirty).go();
      await old.customStatement('PRAGMA user_version = 60');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await db.select(db.journalDirty).get()).map((d) => d.accountId), [
        account,
      ]);
      await db.customStatement('PRAGMA user_version = 60');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      expect(await again.select(again.journalDirty).get(), hasLength(1));
    });

    test('migrates a version 48 database: subcategories, every category '
        'staying top-level, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      final before = await old.select(old.categories).get();
      expect(before, isNotEmpty);
      // SQLite cannot drop a column with a foreign key, so the version 48
      // table is built again without it.
      await old.customStatement('PRAGMA foreign_keys = OFF');
      await old.customStatement(
        'CREATE TABLE categories_48 AS SELECT id, key, name, type, '
        'is_daily_spending, share_uid FROM categories',
      );
      await old.customStatement('DROP TABLE categories');
      await old.customStatement(
        'ALTER TABLE categories_48 RENAME TO categories',
      );
      await old.customStatement('PRAGMA user_version = 48');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await columns(db, 'categories'))['parent_id'], isFalse);
      final after = await db.select(db.categories).get();
      expect(after.map((c) => (c.id, c.name)), [
        for (final c in before) (c.id, c.name),
      ]);
      expect(after.every((c) => c.parentId == null), isTrue);
      await db.customStatement('PRAGMA user_version = 48');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 58 database: invoice payments, the pay-to '
        'account and certificates, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE invoice_payments');
      for (final column in ['pay_to_account_id', 'certificate_on']) {
        await old.customStatement('ALTER TABLE invoices DROP COLUMN $column');
      }
      await old.customStatement(
        'INSERT INTO invoices (number, client, issued_on, bill_by, '
        'hours_detail, withholding, fees_minor, fees_shown_minor, currency, '
        "created_at) VALUES ('INV-0012', 'Darkzel Ltd', 0, 'hours', "
        "'total', 'deducts', 440625, 440625, 'USD', 0)",
      );
      await old.customStatement('PRAGMA user_version = 58');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await tableNames(db), contains('invoice_payments'));
      expect(
        (await columns(db, 'invoices')).keys,
        containsAll(['pay_to_account_id', 'certificate_on']),
      );
      final kept = (await db.select(db.invoices).get()).single;
      expect(kept.number, 'INV-0012');
      expect(kept.payToAccountId, isNull);
      expect(kept.certificateOn, isNull);
      await db.customStatement('PRAGMA user_version = 58');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 57 database: retainers on contracts kept as '
        'they were, jobs with milestones, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE milestones');
      await old.customStatement('DROP TABLE job_changes');
      await old.customStatement('DROP TABLE engagements');
      for (final column in [
        'fee_minor',
        'included_minutes',
        'rollover',
        'invoice_day',
      ]) {
        await old.customStatement('ALTER TABLE contracts DROP COLUMN $column');
      }
      await old.customStatement('ALTER TABLE invoices DROP COLUMN bills_for');
      await old.customStatement(
        'INSERT INTO contracts (client, currency, pricing, rate_minor, '
        'hours_per_day, part_day, invoice_every, due_days, created_at) '
        "VALUES ('Darkzel', 'USD', 'byDay', 25000, 8, 'exactHours', "
        "'monthEnd', 15, 0)",
      );
      await old.customStatement('PRAGMA user_version = 57');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(
        await tableNames(db),
        containsAll(['engagements', 'milestones', 'job_changes']),
      );
      expect((await columns(db, 'invoices')).keys, contains('bills_for'));
      final kept = (await db.select(db.contracts).get()).single;
      expect(kept.rateMinor, 25000);
      expect(kept.feeMinor, 0);
      expect(kept.includedMinutes, 0);
      expect(kept.rollover, 'none');
      expect(kept.invoiceDay, 1);
      await db.customStatement('PRAGMA user_version = 57');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 56 database: invoices keep the withholding '
        'rate they were made with, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement(
        'ALTER TABLE invoices DROP COLUMN withholding_rate',
      );
      await old.customStatement('PRAGMA user_version = 56');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(
        (await columns(db, 'invoices')).keys,
        contains('withholding_rate'),
      );
      await db.customStatement('PRAGMA user_version = 56');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 55 database: contracts, hours kept without '
        'a project, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE contract_projects');
      await old.customStatement('DROP TABLE contracts');
      await old.customStatement(
        'ALTER TABLE hour_entries DROP COLUMN project_id',
      );
      await old.customStatement('ALTER TABLE invoices DROP COLUMN pay_to');
      await old.customStatement(
        'INSERT INTO hour_entries (client, what, day, minutes, created_at) '
        "VALUES ('Amani Ltd', 'Review', 0, 90, 0)",
      );
      await old.customStatement('PRAGMA user_version = 55');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(
        await tableNames(db),
        containsAll(['contracts', 'contract_projects']),
      );
      expect((await columns(db, 'hour_entries')).keys, contains('project_id'));
      expect((await columns(db, 'invoices')).keys, contains('pay_to'));
      final hours = await db.select(db.hourEntries).get();
      expect(hours.single.minutes, 90);
      expect(hours.single.projectId, isNull);
      await db.customStatement('PRAGMA user_version = 55');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 54 database: skipped items, none skipped, and '
        'is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE skipped_items');
      await old.customStatement('PRAGMA user_version = 54');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await tableNames(db), contains('skipped_items'));
      expect(await db.select(db.skippedItems).get(), isEmpty);
      await db.customStatement('PRAGMA user_version = 54');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 53 database: each day\'s daily amount, with '
        'no rows for the days before, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE daily_amounts');
      await old.customStatement('PRAGMA user_version = 53');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await tableNames(db), contains('daily_amounts'));
      expect(await db.select(db.dailyAmounts).get(), isEmpty);
      await db.customStatement('PRAGMA user_version = 53');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 52 database: Recently deleted transactions, '
        'and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE deleted_transactions');
      await old.customStatement('PRAGMA user_version = 52');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await tableNames(db), contains('deleted_transactions'));
      expect(await db.select(db.deletedTransactions).get(), isEmpty);
      await db.customStatement('PRAGMA user_version = 52');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 51 database: rows hidden from totals, every '
        'row counted as before, and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 9),
            ),
          );
      await old
          .into(old.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 18, 17),
              amountMinor: 320000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.sms,
            ),
          );
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN hidden_from_totals',
      );
      await old.customStatement('PRAGMA user_version = 51');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await columns(db, 'transactions'))['hidden_from_totals'], isTrue);
      expect(
        (await db.select(db.transactions).getSingle()).hiddenFromTotals,
        isFalse,
      );
      await db.customStatement('PRAGMA user_version = 51');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 49 database: no table changes, and a category '
        'from a similar payee is kept and read', () async {
      final old = AppDatabase(NativeDatabase(file));
      final before = await old.select(old.categories).get();
      await old.customStatement('PRAGMA user_version = 49');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await db.select(db.categories).get(), before);
      // The word version 50 is for, which version 49 could not read.
      final account = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 9),
            ),
          );
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 27, 9),
              amountMinor: 50000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.sms,
              autoCategoryId: Value(before.first.id),
              autoCategorySource: const Value(SuggestionSource.similarPayee),
              autoCategoryConfidence: const Value(0.9),
            ),
          );
      final stored = await db
          .customSelect(
            'SELECT auto_category_source AS source FROM transactions',
          )
          .map((row) => row.read<String>('source'))
          .getSingle();
      expect(stored, 'similarPayee');
      expect(
        (await db.select(db.transactions).getSingle()).autoCategorySource,
        SuggestionSource.similarPayee,
      );
    });

    test('migrates a version 50 database: payees made one and split again, '
        'and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      final payee = await old
          .into(old.payees)
          .insert(PayeesCompanion.insert(displayName: 'John Kamau'));
      for (final table in [
        'payee_merge_moves',
        'payee_merges',
        'payees_apart',
      ]) {
        await old.customStatement('DROP TABLE $table');
      }
      await old.customStatement('PRAGMA user_version = 50');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(
        await tableNames(db),
        containsAll(['payee_merges', 'payee_merge_moves', 'payees_apart']),
      );
      expect((await db.select(db.payees).getSingle()).id, payee);
      final merge = await db
          .into(db.payeeMerges)
          .insert(
            PayeeMergesCompanion.insert(
              payeeId: payee,
              formerName: 'JOHN KAMAU',
              mergedAt: DateTime.utc(2026, 11, 29),
            ),
          );
      await db
          .into(db.payeeMergeMoves)
          .insert(
            PayeeMergeMovesCompanion.insert(
              mergeId: merge,
              kind: PayeeMergeMoveKind.identifier,
              rowId: 1,
            ),
          );
      await db.customStatement('PRAGMA user_version = 50');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      expect(
        (await again.select(again.payeeMergeMoves).getSingle()).kind,
        PayeeMergeMoveKind.identifier,
      );
    });

    /// Takes the current schema in [old] back to version 44, before the
    /// M-Pesa family of accounts.
    Future<void> toVersion44(AppDatabase old) async {
      await toVersion45(old);
      for (final (table, column) in [
        ('accounts', 'family_of'),
        ('transactions', 'other_balance_minor'),
        ('savings_readings', 'from_message'),
      ]) {
        await old.customStatement('ALTER TABLE $table DROP COLUMN $column');
      }
      await old.customStatement('PRAGMA user_version = 44');
    }

    test('migrates a version 44 database: the M-Pesa family of accounts, '
        'and is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      await toVersion44(old);
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await columns(db, 'accounts'))['family_of'], isFalse);
      expect(
        (await columns(db, 'transactions'))['other_balance_minor'],
        isFalse,
      );
      expect(
        (await columns(db, 'savings_readings')).keys,
        contains('from_message'),
      );
      // What was there stays, in no family.
      final account = await db.select(db.accounts).getSingle();
      expect(account.name, 'M-Pesa');
      expect(account.familyOf, isNull);
      await db.customStatement('PRAGMA user_version = 44');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
    });

    test('migrates a version 43 database: the other side\'s code, and is '
        'safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await toVersion43(old);
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(await columns(db, 'transactions'), contains('linked_receipt_no'));
      await db.customStatement('PRAGMA user_version = 43');
      await db.close();
      final again = AppDatabase(NativeDatabase(file));
      addTearDown(again.close);
      expect(await userVersion(again), again.schemaVersion);
      expect(
        await columns(again, 'transactions'),
        contains('linked_receipt_no'),
      );
    });

    /// Takes the current schema in [old] back to version 42, before money
    /// between spaces.
    Future<void> toVersion42(AppDatabase old) async {
      await toVersion43(old);
      for (final trigger in [
        'journal_dirty_balance_record_insert',
        'journal_dirty_balance_record_update',
        'journal_dirty_balance_record_delete',
      ]) {
        await old.customStatement('DROP TRIGGER $trigger');
      }
      await old.customStatement('DROP TABLE balance_records');
      for (final (table, column) in [
        ('accounts', 'linked_space_id'),
        ('accounts', 'linked_account_id'),
        ('transactions', 'link_id'),
        ('transactions', 'linked_space_id'),
      ]) {
        await old.customStatement('ALTER TABLE $table DROP COLUMN $column');
      }
      await old.customStatement('PRAGMA user_version = 42');
    }

    test('migrates a version 42 database: money between spaces', () async {
      final old = AppDatabase(NativeDatabase(file));
      final wallet = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      await toVersion42(old);
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect(
        (await columns(db, 'accounts')).keys,
        containsAll(['linked_space_id', 'linked_account_id']),
      );
      expect(
        (await columns(db, 'transactions')).keys,
        containsAll(['link_id', 'linked_space_id']),
      );
      expect(await tableNames(db), contains('balance_records'));

      // A balance record marks its account for the journal, as a
      // transaction does, and goes with its account.
      await db.delete(db.journalDirty).go();
      await db
          .into(db.balanceRecords)
          .insert(
            BalanceRecordsCompanion.insert(
              accountId: wallet,
              occurredAt: DateTime.utc(2026, 11, 20, 14, 6),
              amountMinor: 65000,
              direction: TransactionDirection.inflow,
              linkId: 'link-1',
              spaceId: 'stall',
            ),
          );
      expect(
        [for (final d in await db.select(db.journalDirty).get()) d.accountId],
        [wallet],
      );
      // One record per link.
      await expectLater(
        db
            .into(db.balanceRecords)
            .insert(
              BalanceRecordsCompanion.insert(
                accountId: wallet,
                occurredAt: DateTime.utc(2026, 11, 20, 14, 6),
                amountMinor: 65000,
                direction: TransactionDirection.inflow,
                linkId: 'link-1',
                spaceId: 'stall',
              ),
            ),
        throwsA(isA<SqliteException>()),
      );
      await (db.delete(db.accounts)..where((a) => a.id.equals(wallet))).go();
      expect(await db.select(db.balanceRecords).get(), isEmpty);
    });

    test('the version 43 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 42');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await columns(db, 'transactions'), contains('link_id'));
      expect(await db.select(db.balanceRecords).get(), isEmpty);
    });

    /// Takes the current schema in [old] back to version 41, before sending
    /// to Firefly III.
    Future<void> toVersion41(AppDatabase old) async {
      await toVersion42(old);
      for (final trigger in [
        'firefly_outbox_transaction_insert',
        'firefly_outbox_transaction_update',
        'firefly_outbox_transaction_delete',
      ]) {
        await old.customStatement('DROP TRIGGER $trigger');
      }
      for (final table in [
        'firefly_outbox',
        'firefly_sent',
        'firefly_accounts',
      ]) {
        await old.customStatement('DROP TABLE $table');
      }
      await old.customStatement('PRAGMA user_version = 41');
    }

    test('migrates a version 41 database: the Firefly III outbox', () async {
      final old = AppDatabase(NativeDatabase(file));
      final wallet = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      await old
          .into(old.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: wallet,
              occurredAt: DateTime.utc(2026, 11, 3),
              amountMinor: 45000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.manual,
            ),
          );
      await toVersion41(old);
      await old.close();

      var db = AppDatabase(NativeDatabase(file));
      expect(await userVersion(db), db.schemaVersion);
      expect(
        await tableNames(db),
        containsAll(['firefly_outbox', 'firefly_sent', 'firefly_accounts']),
      );
      // What was there stays, and nothing is queued: sending is off.
      expect(await db.select(db.transactions).get(), hasLength(1));
      expect(await db.select(db.fireflyOutbox).get(), isEmpty);
      // Running the step again changes nothing.
      await db.customStatement('PRAGMA user_version = 41');
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);

      // The triggers fill the outbox once the space is sent.
      await db
          .into(db.appSettings)
          .insert(
            AppSettingsCompanion.insert(key: 'firefly.sending', value: 'true'),
          );
      await db
          .update(db.transactions)
          .write(const TransactionsCompanion(amountMinor: Value(46000)));
      expect((await db.select(db.fireflyOutbox).get()).single.action, 'send');
    });

    /// Takes the current schema in [old] back to version 40, before savings
    /// accounts.
    Future<void> toVersion40(AppDatabase old) async {
      await toVersion41(old);
      await old.customStatement('DROP INDEX goals_saved_in_pocket');
      await old.customStatement(
        'ALTER TABLE goals DROP COLUMN saved_in_pocket_id',
      );
      for (final table in [
        'savings_readings',
        'savings_entries',
        'savings_pockets',
      ]) {
        await old.customStatement('DROP TABLE $table');
      }
      await old.customStatement('ALTER TABLE accounts DROP COLUMN product');
      await old.customStatement('PRAGMA user_version = 40');
    }

    test('migrates a version 40 database: savings accounts', () async {
      final old = AppDatabase(NativeDatabase(file));
      final wallet = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      await old
          .into(old.goals)
          .insert(
            GoalsCompanion.insert(
              name: 'Christmas',
              targetMinor: 1000000,
              savedMinor: const Value(320000),
            ),
          );
      await toVersion40(old);
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(db.schemaVersion, 62);
      expect((await columns(db, 'accounts'))['product'], isFalse);
      expect((await columns(db, 'goals'))['saved_in_pocket_id'], isFalse);
      expect(
        await tableNames(db),
        containsAll(['savings_pockets', 'savings_entries', 'savings_readings']),
      );
      final indexes = await db
          .customSelect("SELECT name FROM sqlite_master WHERE type = 'index'")
          .map((r) => r.read<String>('name'))
          .get();
      expect(
        indexes,
        containsAll([
          'goals_saved_in_pocket',
          'savings_entries_pocket',
          'savings_readings_pocket',
        ]),
      );

      // What was there stays, and nothing becomes a savings account by
      // itself.
      final account = await db.select(db.accounts).getSingle();
      expect(account.name, 'M-Pesa');
      expect(account.product, isNull);
      var goal = await db.select(db.goals).getSingle();
      expect(goal.savedMinor, 320000);
      expect(goal.savedInPocketId, isNull);
      expect(await db.select(db.savingsPockets).get(), isEmpty);

      // The new tables hold together as the app uses them.
      final savings = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'Chumz',
              type: AccountType.moneyMarket,
              openingDate: DateTime.utc(2026, 11),
              product: const Value('chumz'),
            ),
          );
      Future<int> pocket(String code) => db
          .into(db.savingsPockets)
          .insert(
            SavingsPocketsCompanion.insert(
              accountId: savings,
              code: code,
              name: code,
            ),
          );
      final first = await pocket('CH12345');
      final second = await pocket('CH67890');
      // One pocket per code on an account.
      await expectLater(pocket('CH12345'), throwsA(isA<SqliteException>()));
      final paidIn = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: savings,
              occurredAt: DateTime.utc(2026, 11, 21, 9),
              amountMinor: 5000,
              direction: TransactionDirection.inflow,
              source: TransactionSource.manual,
              transferAccountId: Value(wallet),
            ),
          );
      await db
          .into(db.savingsEntries)
          .insert(
            SavingsEntriesCompanion.insert(
              transactionId: Value(paidIn),
              pocketId: Value(first),
              kind: SavingsEntryKind.paidIn,
            ),
          );
      Future<int> reading(int pocketId) => db
          .into(db.savingsReadings)
          .insert(
            SavingsReadingsCompanion.insert(
              pocketId: pocketId,
              at: DateTime.utc(2026, 11, 21, 10),
              balanceMinor: 320000,
            ),
          );
      await reading(first);
      await reading(second);
      // One balance per pocket at a time.
      await expectLater(reading(first), throwsA(isA<SqliteException>()));
      expect(
        (await db.select(db.savingsReadings).get()).every(
          (r) => r.gapIsInterest,
        ),
        isTrue,
      );

      // A pocket backs one goal, and a goal lets go of a pocket that goes.
      await db
          .update(db.goals)
          .write(GoalsCompanion(savedInPocketId: Value(first)));
      await expectLater(
        db
            .into(db.goals)
            .insert(
              GoalsCompanion.insert(
                name: 'Second',
                targetMinor: 100,
                savedInPocketId: Value(first),
              ),
            ),
        throwsA(isA<SqliteException>()),
      );
      // An entry goes with its transaction; pockets, their balances and
      // the goal's link go with the account.
      await (db.delete(
        db.transactions,
      )..where((t) => t.id.equals(paidIn))).go();
      expect(await db.select(db.savingsEntries).get(), isEmpty);
      await (db.delete(db.accounts)..where((a) => a.id.equals(savings))).go();
      expect(await db.select(db.savingsPockets).get(), isEmpty);
      expect(await db.select(db.savingsReadings).get(), isEmpty);
      goal = await db.select(db.goals).getSingle();
      expect(goal.savedInPocketId, isNull);
      expect(goal.savedMinor, 320000);
    });

    test('the version 41 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 40');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await columns(db, 'accounts'), contains('product'));
      expect(await columns(db, 'goals'), contains('saved_in_pocket_id'));
      expect(await db.select(db.savingsPockets).get(), isEmpty);
    });

    test('migrates a version 17 database: moved transactions', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE moved_transactions');
      await old.customStatement('PRAGMA user_version = 17');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.movedTransactions).get(), isEmpty);
    });

    test('migrates a version 32 database: own transfers and claimed '
        'balances', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 11),
            ),
          );
      // A balance saved from "Check this message" before claims existed.
      await old
          .into(old.reviewItems)
          .insert(
            ReviewItemsCompanion.insert(
              institutionId: 'mpesa',
              sender: 'MPESA',
              receivedAt: DateTime.utc(2026, 11, 2),
              messageHash: 'checked',
              reason: 'no rule matched',
            ),
          );
      for (final (hash, balance) in [('checked', 3800000), ('parsed', 5000)]) {
        await old
            .into(old.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: account,
                occurredAt: DateTime.utc(2026, 11, 2),
                amountMinor: 100,
                direction: TransactionDirection.outflow,
                source: TransactionSource.sms,
                messageHash: Value(hash),
                balanceAfterMinor: Value(balance),
              ),
            );
      }
      await old.customStatement('DROP TABLE declined_transfers');
      // transfer_account_id stays: SQLite cannot drop a foreign key column,
      // and the step adds it only when missing.
      for (final column in [
        'claimed_balance_minor',
        'owed_after_minor',
        'owed_due_at',
      ]) {
        await old.customStatement(
          'ALTER TABLE transactions DROP COLUMN $column',
        );
      }
      await old.customStatement('PRAGMA user_version = 32');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final rows = {
        for (final r in await db.select(db.transactions).get())
          r.messageHash: r,
      };
      expect(rows['checked']!.balanceAfterMinor, isNull);
      expect(rows['checked']!.claimedBalanceMinor, 3800000);
      expect(rows['parsed']!.balanceAfterMinor, 5000);
      expect(rows['parsed']!.claimedBalanceMinor, isNull);
      expect(await db.select(db.declinedTransfers).get(), isEmpty);
    });

    test('the version 33 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('PRAGMA user_version = 32');
      await old.close();
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
    });

    test(
      'migrates a version 33 database: the journal from every record',
      () async {
        final old = AppDatabase(NativeDatabase(file));
        Future<int> account(String name, AccountType type) => old
            .into(old.accounts)
            .insert(
              AccountsCompanion.insert(
                name: name,
                type: type,
                openingBalanceMinor: const Value(100000),
                openingDate: DateTime.utc(2026, 11),
              ),
            );
        final mpesa = await account('M-Pesa', AccountType.mpesa);
        final kcb = await account('KCB', AccountType.bank);
        var n = 0;
        Future<int> add(
          int accountId,
          int day,
          int amount,
          TransactionDirection direction,
          TransactionKind kind, {
          int fee = 0,
          int? balance,
        }) => old
            .into(old.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: accountId,
                occurredAt: DateTime.utc(2026, 11, day, 9),
                amountMinor: amount,
                direction: direction,
                kind: Value(kind),
                feeMinor: Value(fee),
                source: TransactionSource.sms,
                dedupeKey: Value('k${n++}'),
                balanceAfterMinor: Value(balance),
              ),
            );
        const out = TransactionDirection.outflow;
        const into = TransactionDirection.inflow;
        await add(mpesa, 2, 120000, out, TransactionKind.till, balance: 0);
        await add(mpesa, 3, 20000, into, TransactionKind.fulizaDraw, fee: 200);
        await add(mpesa, 4, 50000, into, TransactionKind.received, balance: 0);
        final sent = await add(
          kcb,
          5,
          30000,
          out,
          TransactionKind.bank,
          fee: 50,
        );
        final got = await add(mpesa, 5, 30000, into, TransactionKind.received);
        await DriftTransactionsRepository(old).match(sent, got);
        await old.customStatement('DROP TABLE postings');
        await old.customStatement('DROP TABLE journal_entries');
        await old.customStatement('PRAGMA user_version = 33');
        await old.close();

        final db = AppDatabase(NativeDatabase(file));
        addTearDown(db.close);
        expect(await userVersion(db), db.schemaVersion);
        final entries = await db.select(db.journalEntries).get();
        final posted = {
          for (final e in entries)
            if (e.sourceKind == JournalSource.transaction) e.sourceId,
        };
        expect(posted, {
          for (final t in await db.select(db.transactions).get()) t.id,
        });
        final journal = JournalRepository(db);
        expect(await journal.unbalanced(), isEmpty);
        expect(
          await reconcileWithOracle(db, at: DateTime.utc(2026, 12)),
          isEmpty,
        );
        expect((await journal.sync()).changed, isFalse);
      },
    );

    test('migrates a version 34 database: entries carry their account and '
        'sync account by account', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 11),
            ),
          );
      for (final (day, balance) in [(2, 9000), (3, 7000)]) {
        await old
            .into(old.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: account,
                occurredAt: DateTime.utc(2026, 11, day),
                amountMinor: 1000,
                direction: TransactionDirection.outflow,
                source: TransactionSource.sms,
                balanceAfterMinor: Value(balance),
              ),
            );
      }
      await JournalRepository(old).rebuild();
      final before = await old.select(old.journalEntries).get();
      // As version 34 left it.
      await old.customStatement('UPDATE journal_entries SET account_id = NULL');
      for (final name in [
        for (final r
            in await old
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type = 'trigger'",
                )
                .get())
          r.read<String>('name'),
      ]) {
        await old.customStatement('DROP TRIGGER $name');
      }
      await old.customStatement('DROP TABLE journal_dirty');
      await old.customStatement('PRAGMA user_version = 34');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final entries = await db.select(db.journalEntries).get();
      // Tagged in place; nothing needed reposting.
      expect(entries, hasLength(before.length));
      expect(entries.map((e) => e.accountId).toSet(), {account});
      // The triggers are back: a new payment marks the account.
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 4),
              amountMinor: 1000,
              direction: TransactionDirection.outflow,
              source: TransactionSource.sms,
            ),
          );
      expect(
        [for (final d in await db.select(db.journalDirty).get()) d.accountId],
        [account],
      );
      final journal = JournalRepository(db);
      expect((await journal.sync()).posted, 1);
      expect((await journal.rebuild()).changed, isFalse);
    });

    test('the version 34 step is safe to run twice', () async {
      final old = AppDatabase(NativeDatabase(file));
      final account = await old
          .into(old.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'Cash',
              type: AccountType.cash,
              openingDate: DateTime.utc(2026, 11),
            ),
          );
      await old
          .into(old.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 11, 2),
              amountMinor: 500,
              direction: TransactionDirection.outflow,
              source: TransactionSource.manual,
            ),
          );
      await old.customStatement('PRAGMA user_version = 33');
      await old.close();
      var db = AppDatabase(NativeDatabase(file));
      final first = await db.select(db.journalEntries).get();
      expect(first, hasLength(2));
      await db.customStatement('PRAGMA user_version = 33');
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.journalEntries).get(), hasLength(2));
    });

    test('migrates a version 31 database: open tabs', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE tab_lines');
      await old.customStatement('DROP TABLE tabs');
      await old.customStatement('PRAGMA user_version = 31');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final tab = await db
          .into(db.tabs)
          .insert(
            TabsCompanion.insert(
              name: 'Table 4',
              openedAt: DateTime.utc(2026, 11, 13),
            ),
          );
      await db
          .into(db.tabLines)
          .insert(
            TabLinesCompanion.insert(
              tabId: tab,
              at: DateTime.utc(2026, 11, 13),
              name: 'Lager',
              quantityMilli: 2000,
              totalMinor: 40000,
            ),
          );
      expect(await db.select(db.tabLines).get(), hasLength(1));
    });

    test('migrates a version 30 database: tots, doubles and crates', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement(
        'ALTER TABLE sale_lines DROP COLUMN measure_id',
      );
      await old.customStatement('DROP TABLE item_measures');
      await old.customStatement('PRAGMA user_version = 30');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final item = await db
          .into(db.items)
          .insert(
            ItemsCompanion.insert(kind: ItemKind.product, name: 'Whisky'),
          );
      await db
          .into(db.itemMeasures)
          .insert(
            ItemMeasuresCompanion.insert(
              itemId: item,
              name: 'Tot',
              units: 30,
              bases: 1,
            ),
          );
      expect(await db.select(db.itemMeasures).get(), hasLength(1));
      final columns = await db
          .customSelect('PRAGMA table_info(sale_lines)')
          .get();
      expect(
        columns.map((c) => c.read<String>('name')),
        contains('measure_id'),
      );
    });

    test('migrates a version 29 database: accounts by number', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('ALTER TABLE accounts DROP COLUMN reference');
      await old.customStatement('DROP INDEX accounts_institution');
      await old.customStatement(
        'CREATE UNIQUE INDEX accounts_institution ON accounts (institution_id)',
      );
      await old.customStatement('PRAGMA user_version = 29');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      // Two accounts at one bank now fit.
      for (final reference in ['0170****4321', '0170****8765']) {
        await db
            .into(db.accounts)
            .insert(
              AccountsCompanion.insert(
                name: 'Equity Bank',
                type: AccountType.bank,
                openingDate: DateTime.utc(2026),
                institutionId: const Value('equity'),
                reference: Value(reference),
              ),
            );
      }
      expect(await db.select(db.accounts).get(), hasLength(2));
    });

    test('migrates a version 28 database: rates by day', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE rate_snapshots');
      await old.customStatement(
        'ALTER TABLE transactions DROP COLUMN fx_rate_currency',
      );
      await old.customStatement('PRAGMA user_version = 28');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.rateSnapshots).get(), isEmpty);
      final columns = await db
          .customSelect("SELECT name FROM pragma_table_info('transactions')")
          .map((row) => row.read<String>('name'))
          .get();
      expect(columns, contains('fx_rate_currency'));
    });

    test('migrates a version 27 database: eTIMS costs', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE etims_costs');
      await old.customStatement('PRAGMA user_version = 27');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.etimsCosts).get(), isEmpty);
    });

    test('migrates a version 26 database: invoices', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE invoice_lines');
      await old.customStatement('DROP TABLE invoices');
      await old.customStatement(
        'ALTER TABLE document_files DROP COLUMN invoice_id',
      );
      await old.customStatement(
        'ALTER TABLE document_files DROP COLUMN position',
      );
      await old.customStatement('PRAGMA user_version = 26');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.invoices).get(), isEmpty);
      expect(await db.select(db.documentFiles).get(), isEmpty);
    });

    test('migrates a version 25 database: hours', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE hour_entries');
      await old.customStatement('PRAGMA user_version = 25');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.hourEntries).get(), isEmpty);
    });

    test('migrates a version 24 database: receipts and files', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE document_files');
      await old.customStatement('ALTER TABLE sales DROP COLUMN receipt_no');
      await old.customStatement('PRAGMA user_version = 24');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.documentFiles).get(), isEmpty);
      expect(await db.select(db.sales).get(), isEmpty);
    });

    test('migrates a version 23 database: withheld tax', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE withheld_taxes');
      await old.customStatement('PRAGMA user_version = 23');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.withheldTaxes).get(), isEmpty);
    });

    test('migrates a version 22 database: day closes', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE day_closes');
      await old.customStatement('PRAGMA user_version = 22');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.dayCloses).get(), isEmpty);
    });

    test('migrates a version 21 database: contacts', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE contacts');
      await old.customStatement('PRAGMA user_version = 21');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.contacts).get(), isEmpty);
    });

    test('migrates a version 20 database: stock', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE sale_lines');
      await old.customStatement('DROP TABLE stock_moves');
      await old.customStatement('DROP TABLE items');
      await old.customStatement(
        'ALTER TABLE quick_records DROP COLUMN item_id',
      );
      await old.customStatement('PRAGMA user_version = 20');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.items).get(), isEmpty);
      expect(await db.select(db.quickRecords).get(), isEmpty);
    });

    test('migrates a version 19 database: quick records', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE quick_records');
      await old.customStatement('PRAGMA user_version = 19');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.quickRecords).get(), isEmpty);
    });

    test('migrates a version 18 database: sales', () async {
      final old = AppDatabase(NativeDatabase(file));
      await old.customStatement('DROP TABLE sale_payments');
      await old.customStatement('DROP TABLE sales');
      await old.customStatement('PRAGMA user_version = 18');
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.sales).get(), isEmpty);
      expect(await db.select(db.salePayments).get(), isEmpty);
    });

    test('migrates a version 10 database: subscriptions', () async {
      final old = await version10();
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        (await columns(db, 'subscriptions')).keys,
        containsAll(['name', 'payee_id', 'frequency', 'next_date', 'status']),
      );
      final index = await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'index' "
            "AND name = 'subscriptions_payee'",
          )
          .get();
      expect(index, hasLength(1));
    });

    test('migrates a version 7 database: statement import records', () async {
      final old = await version7();
      await old.customStatement(
        'INSERT INTO accounts (id, name, type, currency, opening_balance_minor, '
        "opening_date) VALUES (1, 'M-Pesa', 'mpesa', 'KES', 0, 0)",
      );
      await old.customStatement(
        'INSERT INTO imports (account_id, file_hash, period_start, period_end, '
        "imported_at) VALUES (1, 'abc', 0, 0, 0)",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      final kept = await db.select(db.imports).getSingle();
      expect(kept.fileHash, 'abc');
      expect(kept.transactionCount, 0);
      expect(kept.institutionId, isNull);
      expect(kept.result, isNull);
    });

    test('the statement import step is safe to run twice', () async {
      final current = AppDatabase(NativeDatabase(file));
      await current.customStatement('PRAGMA user_version = 7');
      await current.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        (await columns(db, 'imports')).keys,
        containsAll(['institution_id', 'transaction_count', 'result']),
      );
    });

    test('migrates a version 8 database: goals and lending', () async {
      final old = await version8();
      await old.customStatement(
        "INSERT INTO goals (id, name, target_minor) VALUES (1, 'Laptop', 100)",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        await tableNames(db),
        containsAll(['lent_loans', 'loan_payments']),
      );
      final kept = await db.select(db.goals).getSingle();
      expect(kept.targetMinor, 100);
      expect(kept.savedMinor, 0);
    });

    test('the goals and lending step is safe to run twice', () async {
      final current = AppDatabase(NativeDatabase(file));
      await current.customStatement(
        'INSERT INTO lent_loans (id, person, amount_minor, lent_on) '
        "VALUES (1, 'John', 500000, 0)",
      );
      await current.customStatement(
        'INSERT INTO loan_payments (lent_loan_id, paid_on, amount_minor) '
        'VALUES (1, 0, 100000)',
      );
      await current.customStatement('PRAGMA user_version = 8');
      await current.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.lentLoans).get(), hasLength(1));
      expect(await db.select(db.loanPayments).get(), hasLength(1));
    });

    test('a loan payment belongs to exactly one loan', () async {
      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      await expectLater(
        db.customStatement(
          'INSERT INTO loan_payments (paid_on, amount_minor) VALUES (0, 100)',
        ),
        throwsA(isA<SqliteException>()),
      );
    });

    test('migrates a version 9 database: categoriser corrections', () async {
      final old = await version9();
      await old.customStatement(
        'INSERT INTO accounts (id, name, type, currency, opening_balance_minor, '
        "opening_date) VALUES (1, 'Cash', 'cash', 'KES', 0, 0)",
      );
      await old.customStatement(
        'INSERT INTO transactions (account_id, occurred_at, amount_minor, '
        "direction, fee_minor, currency, source) VALUES (1, 0, 5000, 'outflow', "
        "0, 'KES', 'manual')",
      );
      await old.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(
        await tableNames(db),
        containsAll(['category_corrections', 'category_confirmations']),
      );
      expect(await db.select(db.transactions).get(), hasLength(1));
      expect(await db.select(db.categoryCorrections).get(), isEmpty);
    });

    test('the categoriser step is safe to run twice', () async {
      final current = AppDatabase(NativeDatabase(file));
      final category = await current.select(current.categories).get();
      await current
          .into(current.categoryCorrections)
          .insert(
            CategoryCorrectionsCompanion.insert(
              payeeKey: 'name:john',
              categoryId: category.first.id,
              updatedAt: DateTime.utc(2026, 10),
            ),
          );
      await current.customStatement('PRAGMA user_version = 9');
      await current.close();

      final db = AppDatabase(NativeDatabase(file));
      addTearDown(db.close);
      expect(await userVersion(db), db.schemaVersion);
      expect(await db.select(db.categoryCorrections).get(), hasLength(1));
    });

    test(
      'the debt planner and SMS capture steps are safe to run twice',
      () async {
        final current = AppDatabase(NativeDatabase(file));
        await current.customStatement(
          'INSERT INTO debts (id, lender, type, starting_balance_minor) '
          "VALUES (1, 'Test Bank', 'bankLoan', 50000)",
        );
        await current.customStatement(
          'INSERT INTO debt_instalments (debt_id, due_date, amount_minor) '
          'VALUES (1, 0, 100)',
        );
        await current.customStatement(
          'INSERT INTO review_items (institution_id, sender, received_at, '
          "message_hash, body, reason) VALUES ('mpesa', 'MPESA', 0, 'h', 'b', 'r')",
        );
        await current.customStatement('PRAGMA user_version = 5');
        await current.close();

        final db = AppDatabase(NativeDatabase(file));
        addTearDown(db.close);
        expect(await userVersion(db), db.schemaVersion);
        expect(await db.select(db.debts).get(), hasLength(1));
        expect(await db.select(db.debtInstalments).get(), hasLength(1));
        expect(await db.select(db.reviewItems).get(), hasLength(1));
      },
    );

    test(
      'migrates a version 35 database: Ask tables, safe to run twice',
      () async {
        final old = AppDatabase(NativeDatabase(file));
        for (final t in [
          'ask_messages',
          'ask_conversations',
          'ask_shortcuts',
        ]) {
          await old.customStatement('DROP TABLE $t');
        }
        await old.customStatement('PRAGMA user_version = 35');
        await old.close();

        final db = AppDatabase(NativeDatabase(file));
        expect(await userVersion(db), db.schemaVersion);
        final id = await db
            .into(db.askConversations)
            .insert(
              AskConversationsCompanion.insert(
                title: 'Food spending',
                createdAt: DateTime.utc(2026, 11, 2),
                updatedAt: DateTime.utc(2026, 11, 2),
              ),
            );
        await db.customStatement('PRAGMA user_version = 35');
        await db.close();

        final again = AppDatabase(NativeDatabase(file));
        addTearDown(again.close);
        expect(await userVersion(again), again.schemaVersion);
        final kept = await again.select(again.askConversations).getSingle();
        expect(kept.id, id);
      },
    );
  });
}
