import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/statement_imports_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/statements/application/statement_importer.dart';
import 'package:ujumbe/ujumbe.dart' show dedupeKeyFor;

import '../../domain/fixtures.dart';
import '../../helpers/statement_samples.dart';
import '../../helpers/test_app.dart';

// Two accounts at one institution, such as two M-Pesa lines: a statement
// lands on the one it is for (synthetic statements and messages).
void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late int lineA;
  late int lineB;

  setUp(() async {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
    Future<int> line(String name, String key, int balance, DateTime at) => db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: name,
            type: AccountType.mpesa,
            openingBalanceMinor: Value(balance),
            openingDate: at,
            institutionId: const Value('mpesa'),
            reference: Value('line:$key'),
          ),
        );
    lineA = await line('M-Pesa 1', 'sim-a', kes(900), eat(2026, 10, 30));
    lineB = await line('M-Pesa 2', 'sim-b', 0, eat(2026, 10, 26, 9));
  });

  StatementImporter importer({Map<String, String> phones = const {}}) =>
      StatementImporter(
        extractor: FakePdfTextExtractor({
          'october': mpesaStatementPages(mobileNumber: '0700 000 000'),
        }),
        read: (pages) async => readStatement(pages),
        accounts: DriftAccountsRepository(db),
        transactions: transactions,
        imports: DriftStatementImportsRepository(db),
        institutions: institutionCatalogue,
        now: () => DateTime.utc(2026, 11, 2, 9),
        linePhones: () async => phones,
      );

  TransactionsCompanion payment(
    int accountId,
    DateTime at,
    int amount,
    String receipt, {
    int? balance,
  }) => TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: at,
    amountMinor: amount,
    direction: TransactionDirection.outflow,
    kind: const Value(TransactionKind.sent),
    source: TransactionSource.sms,
    receiptNo: Value(receipt),
    messageHash: Value('message-$receipt'),
    dedupeKey: Value(
      dedupeKeyFor(receipt: receipt, amountMinor: amount, time: at),
    ),
    balanceAfterMinor: Value(balance),
  );

  Future<Account> accountOf(int id) =>
      (db.select(db.accounts)..where((a) => a.id.equals(id))).getSingle();

  test(
    'a statement whose payments came on the second line goes there',
    () async {
      await transactions.addNew([
        payment(
          lineB,
          DateTime.utc(2026, 10, 26, 6, 15),
          150000,
          'TJA0000001',
          balance: 548500,
        ),
        payment(
          lineB,
          DateTime.utc(2026, 10, 26, 10, 45),
          35000,
          'TJA0000004',
          balance: 513500,
        ),
      ]);

      await importer().importPdf(fakePdf('october'));

      final rows = await db.select(db.transactions).get();
      expect(rows.where((r) => r.accountId == lineA), isEmpty);
      expect(rows.where((r) => r.receiptNo == 'TJA0000001'), hasLength(1));
      final a = await accountOf(lineA);
      expect(a.openingBalanceMinor, kes(900), reason: 'line 1 is untouched');
      expect(a.openingDate.toUtc(), eat(2026, 10, 30));
      expect((await db.select(db.imports).getSingle()).accountId, lineB);
    },
  );

  test('money one line sent the other, by its code, does not take the '
      'sender\'s statement to the line it went to', () async {
    // Line 2 got the 1,500 line 1 sent it, under the send's code; line 1's
    // own messages for the month are not here.
    await transactions.addNew([
      TransactionsCompanion.insert(
        accountId: lineB,
        occurredAt: DateTime.utc(2026, 10, 26, 6, 15),
        amountMinor: 150000,
        direction: TransactionDirection.inflow,
        kind: const Value(TransactionKind.received),
        source: TransactionSource.sms,
        receiptNo: const Value('TJA0000001'),
        messageHash: const Value('message-received'),
        balanceAfterMinor: const Value(150000),
      ),
    ]);

    await importer().importPdf(fakePdf('october'));

    expect((await db.select(db.imports).getSingle()).accountId, lineA);
    final b = await accountOf(lineB);
    expect(b.openingBalanceMinor, 0, reason: 'line 2 is untouched');
    expect(b.openingDate.toUtc(), eat(2026, 10, 26, 9));
    final rows = await db.select(db.transactions).get();
    expect(rows.where((r) => r.accountId == lineB), hasLength(1));
  });

  test('a statement goes on the line whose number it prints', () async {
    await importer(
      phones: {'sim-a': '0711 111 111', 'sim-b': '+254 700 000 000'},
    ).importPdf(fakePdf('october'));

    expect((await db.select(db.imports).getSingle()).accountId, lineB);
  });

  test('when nothing tells the lines apart, the first, as before', () async {
    await importer().importPdf(fakePdf('october'));

    expect((await db.select(db.imports).getSingle()).accountId, lineA);
  });

  test('a statement reads the number it is for', () {
    expect(
      readStatement(mpesaStatementPages(mobileNumber: '0700 000 000'))!
          .accountNumber,
      '0700 000 000',
    );
    expect(
      printedAccountNumber('Account Details\nAccount Number: 1234567890\n'),
      '1234567890',
    );
    expect(printedAccountNumber('Statement Period: 01 Oct 2026'), isNull);
  });
}
