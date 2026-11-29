import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/statement_imports_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:pesaclarity/src/features/statements/application/statement_importer.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../domain/fixtures.dart';
import '../../helpers/statement_samples.dart';
import '../../helpers/test_app.dart';

// After a statement import, Balances shows what the statement closes at, and
// the import says it matches only when it does (synthetic statements and
// messages).
void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  final end = eat(2026, 12, 1, 0);

  setUp(() {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
  });

  StatementImporter importer(StatementRead read, {String file = 'kcb'}) =>
      StatementImporter(
        extractor: FakePdfTextExtractor({file: mpesaStatementPages()}),
        read: (_) async => read,
        accounts: DriftAccountsRepository(db),
        transactions: transactions,
        imports: DriftStatementImportsRepository(db),
        institutions: institutionCatalogue,
        now: () => DateTime.utc(2026, 12, 1, 9),
      );

  /// A KCB statement line that prints its date only, as midnight in East
  /// Africa Time.
  ParsedTransaction line(
    int day,
    int amount,
    String ref, {
    int? balance,
    bool inflow = false,
  }) => ParsedTransaction(
    packId: 'kcb_statement',
    packVersion: '0.1.0',
    ruleId: 'mobi',
    type: TransactionType.bank,
    direction: inflow ? Direction.incoming : Direction.outgoing,
    amountMinor: amount,
    currency: 'KES',
    time: DateTime.utc(2026, 11, day - 1, 21),
    timeFromMessage: true,
    rawHash: 'statement-$ref',
    balanceMinor: balance,
    receipt: ref,
  );

  StatementRead kcbStatement(
    List<ParsedTransaction> lines, {
    required int opening,
    required int closing,
  }) => StatementRead(
    institutionId: 'kcb',
    periodStart: DateTime.utc(2026, 11),
    periodEnd: DateTime.utc(2026, 11, 30),
    transactions: lines,
    openingBalanceMinor: opening,
    closingBalanceMinor: closing,
    unreadCount: 0,
    datesOnly: true,
    utcOffset: const Duration(hours: 3),
  );

  /// What Balances shows the one account holds, and its balance check.
  Future<({int shown, List<int> gaps})> balances() async {
    final opening = (await DriftAccountsRepository(db).openings()).single;
    final journal = await JournalRepository(db, clock: () => end).read();
    final check = checkAccount(
      opening,
      await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
      ),
    );
    return (
      shown: journal.heldAt(opening, at: end),
      gaps: [for (final g in check.gaps) g.gapMinor],
    );
  }

  Future<int> account({required DateTime openedAt}) => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'KCB',
          type: AccountType.bank,
          openingDate: openedAt,
          institutionId: const Value('kcb'),
        ),
      );

  var n = 0;
  TransactionsCompanion message(
    int accountId,
    DateTime at,
    int amount, {
    String? ref,
    bool inflow = false,
  }) => TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: at,
    amountMinor: amount,
    direction: inflow
        ? TransactionDirection.inflow
        : TransactionDirection.outflow,
    kind: const Value(TransactionKind.bank),
    source: TransactionSource.sms,
    messageHash: Value('message-${n++}'),
    dedupeKey: Value('${ref ?? ''}|$amount|$n'),
    receiptNo: Value(ref),
  );

  test('a line with only a date goes after the messages of its day, and '
      'Balances ends where the statement does', () async {
    await SmsIngestor(
      accounts: DriftAccountsRepository(db),
      transactions: transactions,
      reviewInbox: DriftReviewInboxRepository(db),
      parse: (packs, messages) async => parseAll(packs, messages),
    ).ingest([
      SmsMessage(
        sender: 'KCB',
        body:
            'Dear JANE DOE, your KCB A/C 123***890 has been credited with KES '
            '5,000.00 from EXAMPLE EMPLOYER on 02/11/2026 at 9:00 AM. Ref: '
            'FT0000000011. Avail Bal KES 10,000.00',
        receivedAt: DateTime.utc(2026, 11, 2, 6, 0, 30),
      ),
      SmsMessage(
        sender: 'KCB',
        body:
            'Dear JANE DOE, your KCB A/C 123***890 has been debited with KES '
            '1,000.00 to EXAMPLE SHOP on 10/11/2026 at 10:00 AM. Ref: '
            'FT0000000012. Avail Bal KES 9,000.00',
        receivedAt: DateTime.utc(2026, 11, 10, 7, 0, 30),
      ),
    ], institutionCatalogue);

    // 10 Nov: the KES 1,000 the message brought, then KES 500 whose
    // message never came.
    final outcome = await importer(
      kcbStatement(
        [
          line(2, kes(5000), 'FT0000000011', balance: kes(10000), inflow: true),
          line(10, kes(1000), 'FT0000000012', balance: kes(9000)),
          line(10, kes(500), 'FT0000000013', balance: kes(8500)),
        ],
        opening: kes(5000),
        closing: kes(8500),
      ),
    ).importPdf(fakePdf('kcb'));

    expect((outcome as StatementImported).summary.reconciles, isTrue);
    final now = await balances();
    expect(now.shown, kes(8500));
    expect(now.gaps, isEmpty);
    final added = (await db.select(db.transactions).get()).singleWhere(
      (r) => r.receiptNo == 'FT0000000013',
    );
    expect(added.occurredAt.toUtc(), DateTime.utc(2026, 11, 10, 7, 0, 1));
  });

  test(
    'a line a message brought keeps the balance the statement prints',
    () async {
      // The account's records start in October; no message printed a
      // balance, and it held KES 10,000 that no message showed.
      final kcb = await account(openedAt: eat(2026, 10, 5));
      await transactions.addNew([
        message(kcb, eat(2026, 10, 5, 13), kes(50000), inflow: true),
        message(kcb, eat(2026, 10, 6), kes(20000)),
        message(kcb, eat(2026, 11, 10), kes(1000), ref: 'FT26314BBBB1'),
        message(kcb, eat(2026, 11, 12), kes(2000), ref: 'FT26316BBBB2'),
      ]);

      final outcome = await importer(
        kcbStatement(
          [
            line(10, kes(1000), 'FT26314BBBB1', balance: kes(39000)),
            line(12, kes(2000), 'FT26316BBBB2', balance: kes(37000)),
          ],
          opening: kes(40000),
          closing: kes(37000),
        ),
      ).importPdf(fakePdf('kcb'));

      expect((outcome as StatementImported).summary.reconciles, isTrue);
      expect((await balances()).shown, kes(37000));
    },
  );

  test('"matches" only when Balances will show the closing balance', () async {
    final kcb = await account(openedAt: eat(2026, 10, 5));
    await transactions.addNew([
      message(kcb, eat(2026, 10, 5, 13), kes(50000), inflow: true),
      message(kcb, eat(2026, 10, 6), kes(20000)),
      message(kcb, eat(2026, 11, 10), kes(1000), ref: 'FT26314BBBB1'),
      message(kcb, eat(2026, 11, 12), kes(2000), ref: 'FT26316BBBB2'),
    ]);

    // Lines that print no balance: the statement adds up on its own, but
    // Balances counts from the account's own opening.
    final outcome = await importer(
      kcbStatement(
        [
          line(10, kes(1000), 'FT26314BBBB1'),
          line(12, kes(2000), 'FT26316BBBB2'),
        ],
        opening: kes(40000),
        closing: kes(37000),
      ),
    ).importPdf(fakePdf('kcb'));

    final summary = (outcome as StatementImported).summary;
    expect((await balances()).shown, kes(27000));
    expect(summary.reconciles, isFalse);
    expect(summary.gapMinor, kes(10000));
  });

  test('a Fuliza access fee is owed, not a gap', () async {
    final mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingBalanceMinor: const Value(5000),
            openingDate: eat(2026, 10, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    await transactions.addNew([
      TransactionsCompanion.insert(
        accountId: mpesa,
        occurredAt: DateTime.utc(2026, 10, 26, 6),
        amountMinor: 15000,
        direction: TransactionDirection.inflow,
        kind: const Value(TransactionKind.fulizaDraw),
        feeMinor: const Value(150),
        owedAfterMinor: const Value(15150),
        receiptNo: const Value('TJB0000001'),
        source: TransactionSource.sms,
        messageHash: const Value('fuliza'),
      ),
      TransactionsCompanion.insert(
        accountId: mpesa,
        occurredAt: DateTime.utc(2026, 10, 26, 6, 0, 5),
        amountMinor: 20000,
        direction: TransactionDirection.outflow,
        kind: const Value(TransactionKind.till),
        // Fuliza's notice carries the code of the payment it paid for.
        receiptNo: const Value('TJB0000001'),
        balanceAfterMinor: const Value(0),
        source: TransactionSource.sms,
        messageHash: const Value('payment'),
      ),
    ]);
    final outcome = await StatementImporter(
      extractor: FakePdfTextExtractor({
        'fuliza': mpesaStatementPages(
          rows: const [
            (
              receipt: 'TJB0000001',
              time: '2026-10-26 09:00:00',
              details: 'OverDraft of Credit Party',
              amount: 15000,
            ),
            (
              receipt: 'TJB0000001',
              time: '2026-10-26 09:00:05',
              details:
                  'Merchant Payment Fuliza M-Pesa to 5000001 - EXAMPLE GROCERS',
              amount: -20000,
            ),
          ],
          opening: 5000,
        ),
      }),
      read: (pages) async => readStatement(pages),
      accounts: DriftAccountsRepository(db),
      transactions: transactions,
      imports: DriftStatementImportsRepository(db),
      institutions: institutionCatalogue,
      now: () => DateTime.utc(2026, 11, 2, 9),
    ).importPdf(fakePdf('fuliza'));

    final summary = (outcome as StatementImported).summary;
    expect(summary.gapMinor, 0);
    expect(summary.reconciles, isTrue);
  });

  test('a payment Fuliza paid in full and its Fuliza line, one code: each '
      'line takes its own', () async {
    final mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 10, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    // As the messages leave them: the payment, and Fuliza's notice that
    // carries its code, kept apart under a key of its own.
    final key = dedupeKeyFor(
      receipt: 'TJC0000003',
      amountMinor: kes(1000),
      time: DateTime.utc(2026, 10, 26, 10, 45),
    );
    final payment = await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: mpesa,
            occurredAt: DateTime.utc(2026, 10, 26, 10, 45),
            amountMinor: kes(1000),
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.till),
            receiptNo: const Value('TJC0000003'),
            balanceAfterMinor: const Value(0),
            counterpartyName: const Value('EXAMPLE GROCERS'),
            source: TransactionSource.sms,
            messageHash: const Value('payment'),
            dedupeKey: Value(key),
          ),
        );
    final draw = await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: mpesa,
            occurredAt: DateTime.utc(2026, 10, 26, 10, 45, 8),
            amountMinor: kes(1000),
            direction: TransactionDirection.inflow,
            kind: const Value(TransactionKind.fulizaDraw),
            feeMinor: Value(kes(10)),
            owedAfterMinor: Value(kes(1010)),
            receiptNo: const Value('TJC0000003'),
            source: TransactionSource.sms,
            messageHash: const Value('notice'),
            dedupeKey: Value('$key|inflow|fulizaDraw'),
          ),
        );
    final outcome = await StatementImporter(
      extractor: FakePdfTextExtractor({
        'fuliza': mpesaStatementPages(
          rows: [
            (
              receipt: 'TJC0000003',
              time: '2026-10-26 13:45:00',
              details: 'OverDraft of Credit Party',
              amount: kes(1000),
            ),
            (
              receipt: 'TJC0000003',
              time: '2026-10-26 13:45:00',
              details:
                  'Merchant Payment Fuliza M-Pesa to 5000001 - EXAMPLE GROCERS',
              amount: -kes(1000),
            ),
          ],
          opening: 0,
        ),
      }),
      read: (pages) async => readStatement(pages),
      accounts: DriftAccountsRepository(db),
      transactions: transactions,
      imports: DriftStatementImportsRepository(db),
      institutions: institutionCatalogue,
      now: () => DateTime.utc(2026, 11, 2, 9),
    ).importPdf(fakePdf('fuliza'));

    final summary = (outcome as StatementImported).summary;
    expect((summary.addedCount, summary.duplicateCount), (0, 2));
    final rows = {
      for (final r in await db.select(db.transactions).get()) r.id: r,
    };
    expect(rows.keys, {payment, draw});
    // The payment keeps the balance its own line prints, not the Fuliza
    // line's.
    expect(rows[payment]!.balanceAfterMinor, 0);
    expect(rows[draw]!.balanceAfterMinor, isNull);
    expect((await balances()).gaps, isEmpty);
  });
}
