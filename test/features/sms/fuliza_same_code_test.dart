import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repair.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_reads_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_twins_store.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/statement_imports_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:pesaclarity/src/features/sms/application/transaction_mapping.dart';
import 'package:pesaclarity/src/features/statements/application/statement_importer.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../domain/fixtures.dart';
import '../../helpers/statement_samples.dart';
import '../../helpers/test_app.dart';

// M-Pesa at nothing pays a till KES 1,000, all of it on Fuliza. Fuliza's
// notice carries the payment's own code, as real ones do (synthetic
// messages).
SmsMessage _m(String body, DateTime at) =>
    SmsMessage(sender: 'MPESA', body: body, receivedAt: at);

final _received = _m(
  'TJC0000001 Confirmed.You have received Ksh500.00 from JOHN KAMAU '
  '0700***002 on 26/10/26 at 9:00 AM  New M-PESA balance is Ksh500.00.',
  DateTime.utc(2026, 10, 26, 6, 0, 4),
);
final _small = _m(
  'TJC0000002 Confirmed. Ksh500.00 paid to EXAMPLE GROCERS. on 26/10/26 at '
  '1:40 PM.New M-PESA balance is Ksh0.00. Transaction cost, Ksh0.00. Amount '
  'you can transact within the day is 499,500.00.',
  DateTime.utc(2026, 10, 26, 10, 40, 5),
);
final _payment = _m(
  'TJC0000003 Confirmed. Ksh1,000.00 paid to EXAMPLE GROCERS. on 26/10/26 '
  'at 1:45 PM.New M-PESA balance is Ksh0.00. Transaction cost, Ksh0.00. '
  'Amount you can transact within the day is 498,500.00.',
  DateTime.utc(2026, 10, 26, 10, 45, 5),
);
final _notice = _m(
  'TJC0000003 Confirmed. Fuliza M-PESA amount is Ksh 1,000.00. Access Fee '
  'charged Ksh 10.00. Total Fuliza M-PESA outstanding amount is Ksh 1,010.00 '
  'due on 25/11/26. To check daily charges, Dial *000#OK Select Query '
  'Charges',
  DateTime.utc(2026, 10, 26, 10, 45, 8),
);

void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late SmsIngestor ingestor;
  final end = eat(2026, 12, 1, 0);
  final mpesa = institutionCatalogue.singleWhere((i) => i.id == 'mpesa');

  setUp(() {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
    ingestor = SmsIngestor(
      accounts: DriftAccountsRepository(db),
      transactions: transactions,
      reviewInbox: DriftReviewInboxRepository(db),
      reads: MessageReadsRepository(db),
      parse: (packs, messages) async => parseAll(packs, messages),
    );
  });

  Future<List<TransactionRecord>> rows() => (db.select(
    db.transactions,
  )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();

  /// Fuliza owed, the fees and the spending for October, as Balances and
  /// Insights show them.
  Future<({int owed, int wallet, int fees, int spending})> figures() async {
    final balances = await JournalRepository(db, clock: () => end).read();
    final opening = (await DriftAccountsRepository(db).openings()).single;
    final totals = LedgerTotals.of(
      await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
      ),
      from: eat(2026, 10, 1, 0),
      to: end,
      journal: balances,
    );
    return (
      owed: balances.fulizaOwedAt(opening, at: end),
      wallet: balances.walletAt(opening, at: end),
      fees: totals.feesMinor,
      spending: totals.spendingMinor,
    );
  }

  ParsedTransaction parsed(SmsMessage m) =>
      parseAll([mpesa.pack], [m]).single as ParsedTransaction;

  for (final noticeFirst in [false, true]) {
    test('a payment Fuliza paid for in full and its notice are two, the '
        '${noticeFirst ? 'notice' : 'payment'} read first', () async {
      await ingestor.ingest([_received, _small], [mpesa]);
      for (final m in noticeFirst ? [_notice, _payment] : [_payment, _notice]) {
        await ingestor.ingest([m], [mpesa]);
      }

      expect(
        [for (final r in await rows()) r.kind],
        [
          TransactionKind.received,
          TransactionKind.till,
          if (noticeFirst) TransactionKind.fulizaDraw,
          TransactionKind.till,
          if (!noticeFirst) TransactionKind.fulizaDraw,
        ],
      );
      expect(await figures(), (
        owed: 101000,
        wallet: 0,
        fees: 1000,
        spending: 150000,
      ));

      // Read again, both stay as they are.
      final again = await ingestor.ingest(
        [_received, _small, _payment, _notice],
        [mpesa],
        again: true,
      );
      expect(again.added, 0);
      expect(again.updated, 0);
      expect(await rows(), hasLength(4));
    });
  }

  final statementRows = <StatementRowSample>[
    (
      receipt: 'TJD0000001',
      time: '2026-10-26 09:00:00',
      details: 'OverDraft of Credit Party',
      amount: 100000,
    ),
    (
      receipt: 'TJD0000001',
      time: '2026-10-26 09:00:00',
      details: 'Merchant Payment Fuliza M-Pesa to 5000001 - EXAMPLE GROCERS',
      amount: -100000,
    ),
    (
      receipt: 'TJD0000002',
      time: '2026-10-27 09:00:00',
      details: 'Funds received from - 0700***002 JOHN KAMAU',
      amount: 300000,
    ),
  ];

  Future<StatementImportSummary> importStatement() async {
    final outcome = await StatementImporter(
      extractor: FakePdfTextExtractor({
        'fuliza': mpesaStatementPages(rows: statementRows, opening: 0),
      }),
      read: (pages) async => readStatement(pages),
      accounts: DriftAccountsRepository(db),
      transactions: transactions,
      imports: DriftStatementImportsRepository(db),
      institutions: institutionCatalogue,
      now: () => DateTime.utc(2026, 11, 2, 9),
    ).importPdf(fakePdf('fuliza'));
    return (outcome as StatementImported).summary;
  }

  test(
    'a statement keeps the payment and the Fuliza line with its code',
    () async {
      final summary = await importStatement();

      expect(summary.addedCount, 3);
      expect(summary.gapMinor, 0);
      expect(
        [for (final r in await rows()) (r.direction, r.amountMinor)],
        [
          (TransactionDirection.inflow, 100000),
          (TransactionDirection.outflow, 100000),
          (TransactionDirection.inflow, 300000),
        ],
      );
      expect((await figures()).spending, 100000);
    },
  );

  group('the repair on update puts back apart what an earlier version kept '
      'as one', () {
    Future<void> repairedAndReadAgain() async {
      await repairBalancesOnce(db);
      expect(await figures(), (
        owed: 101000,
        wallet: 0,
        fees: 1000,
        spending: 150000,
      ));
      // The messages read again later add nothing more.
      final again = await ingestor.ingest(
        [_received, _small, _payment, _notice],
        [mpesa],
        again: true,
      );
      expect(again.added, 0);
      expect(await rows(), hasLength(4));
      expect(await figures(), (
        owed: 101000,
        wallet: 0,
        fees: 1000,
        spending: 150000,
      ));
    }

    test('the notice merged into the payment', () async {
      await ingestor.ingest([_received, _small, _payment], [mpesa]);
      // As the earlier version stored the notice.
      final payment = (await rows()).last;
      await mergeTwin(
        db,
        payment,
        transactionFromParsed(parsed(_notice), accountId: payment.accountId),
      );
      expect((await figures()).owed, isNot(101000));

      await repairedAndReadAgain();
      final [..., till, draw] = await rows();
      expect(till.kind, TransactionKind.till);
      expect(till.feeMinor, 0);
      expect(till.owedAfterMinor, isNull);
      expect(till.twinMessageHash, isNull);
      expect(draw.kind, TransactionKind.fulizaDraw);
      expect(draw.feeMinor, 1000);
      // The message the payment took in might not be the notice's.
      expect(draw.messageHash, isNull);
    });

    test('the payment merged into the notice', () async {
      await ingestor.ingest([_received, _small, _notice], [mpesa]);
      final notice = (await rows()).last;
      await mergeTwin(
        db,
        notice,
        transactionFromParsed(parsed(_payment), accountId: notice.accountId),
      );
      expect((await figures()).spending, 50000);

      await repairedAndReadAgain();
      // Read again, the payment written back is read in full.
      final payment = (await rows()).singleWhere(
        (r) => r.messageHash == hashMessageBody(_payment.body),
      );
      expect(payment.kind, TransactionKind.till);
      expect(payment.counterpartyName, 'EXAMPLE GROCERS');
      expect(payment.balanceAfterMinor, 0);
    });

    test(
      'a payment that printed the access fee as its own cost keeps it',
      () async {
        // KES 9,000 sent with KES 90 on M-Pesa: Fuliza draws the 9,000, and
        // the wallet pays the cost, which is 1% too.
        final account = await db
            .into(db.accounts)
            .insert(
              AccountsCompanion.insert(
                name: 'M-Pesa',
                type: AccountType.mpesa,
                openingDate: eat(2026, 10, 1, 0),
                institutionId: const Value('mpesa'),
              ),
            );
        Future<int> insert(TransactionsCompanion row) =>
            db.into(db.transactions).insert(row);
        await insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: eat(2026, 10, 20),
            amountMinor: 9000,
            direction: TransactionDirection.inflow,
            kind: const Value(TransactionKind.received),
            source: TransactionSource.sms,
            receiptNo: const Value('TJF0000001'),
            messageHash: const Value('in'),
            balanceAfterMinor: const Value(9000),
          ),
        );
        // As the earlier version stored them: the notice merged in.
        final sent = await insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: eat(2026, 10, 26, 13, 45),
            amountMinor: 900000,
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.sent),
            feeMinor: const Value(9000),
            source: TransactionSource.sms,
            receiptNo: const Value('TJF0000002'),
            messageHash: const Value('sent'),
            twinMessageHash: const Value('notice'),
            balanceAfterMinor: const Value(0),
            owedAfterMinor: const Value(909000),
          ),
        );

        expect((await repairBalancesOnce(db))!.fulizaSplit, 1);
        final payment = await (db.select(
          db.transactions,
        )..where((t) => t.id.equals(sent))).getSingle();
        expect(payment.feeMinor, 9000);
        final draw = (await rows()).singleWhere(
          (r) => r.kind == TransactionKind.fulizaDraw,
        );
        expect(draw.feeMinor, 9000);
      },
    );

    test('a bank\'s confirmation the payment kept goes back to the payment '
        'when read again, not to the draw', () async {
      // KCB confirms an M-Pesa payment to its paybill, with M-Pesa's code;
      // Fuliza paid all of it.
      final kcb = institutionCatalogue.singleWhere((i) => i.id == 'kcb');
      final paybill = _m(
        'TJC0000005 Confirmed. Ksh1,000.00 sent to KCB for account '
        '123***7890 on 26/10/26 at 1:45 PM New M-PESA balance is Ksh0.00. '
        'Transaction cost, Ksh0.00.',
        DateTime.utc(2026, 10, 26, 10, 45, 5),
      );
      final fuliza = _m(
        'TJC0000005 Confirmed. Fuliza M-PESA amount is Ksh 1,000.00. Access '
        'Fee charged Ksh 10.00. Total Fuliza M-PESA outstanding amount is Ksh '
        '1,010.00 due on 25/11/26. To check daily charges, Dial *000#OK '
        'Select Query Charges',
        DateTime.utc(2026, 10, 26, 10, 45, 8),
      );
      final confirmation = SmsMessage(
        sender: 'KCB',
        body:
            'Ksh 1000.00 sent to KCB Pay Bill 522522 for account 123***7890 '
            'JOHN KAMAU has been received on 26/10/2026 at 01:45 PM. M-PESA '
            'ref TJC0000005. To reverse this transaction, SMS this message '
            'to 16120',
        receivedAt: DateTime.utc(2026, 10, 26, 10, 45, 20),
      );
      await ingestor.ingest([paybill], [mpesa]);
      // As the earlier version stored them: KCB's confirmation took the
      // payment's twin, and the notice, merged in after it, was set aside.
      final payment = (await rows()).single;
      final kcbReading =
          parseAll([kcb.pack], [confirmation]).single as ParsedTransaction;
      await mergeTwin(
        db,
        payment,
        transactionFromParsed(kcbReading, accountId: payment.accountId),
      );
      await mergeTwin(
        db,
        (await rows()).single,
        transactionFromParsed(parsed(fuliza), accountId: payment.accountId),
      );
      expect((await rows()).single.twinMessageHash, kcbReading.rawHash);

      await repairBalancesOnce(db);
      final draw = (await rows()).singleWhere(
        (r) => r.kind == TransactionKind.fulizaDraw,
      );
      expect(draw.messageHash, isNull);

      // Read again: KCB's confirmation is the payment's, and the draw stays.
      await SmsIngestor(
        accounts: DriftAccountsRepository(db),
        transactions: transactions,
        reviewInbox: DriftReviewInboxRepository(db),
        reads: MessageReadsRepository(db),
        parse: (packs, messages) async => parseAll(packs, messages),
      ).ingest([paybill, fuliza, confirmation], [mpesa, kcb], again: true);
      expect(
        [
          for (final r in await rows())
            (r.direction, r.kind, r.amountMinor, r.twinMessageHash),
        ],
        [
          (
            TransactionDirection.outflow,
            TransactionKind.paybill,
            100000,
            kcbReading.rawHash,
          ),
          (
            TransactionDirection.inflow,
            TransactionKind.fulizaDraw,
            100000,
            null,
          ),
        ],
      );
    });

    test('a statement whose payment line was dropped', () async {
      await importStatement();
      // The earlier version never stored the payment line.
      await (db.delete(db.transactions)..where(
            (t) => t.direction.equalsValue(TransactionDirection.outflow),
          ))
          .go();
      expect((await figures()).spending, 0);

      await repairBalancesOnce(db);
      expect((await figures()).spending, 100000);
      expect(await rows(), hasLength(3));
      // Once: the person removes it, and a reader update runs the repair
      // again, which leaves it removed.
      await (db.delete(db.transactions)..where(
            (t) => t.direction.equalsValue(TransactionDirection.outflow),
          ))
          .go();
      await DriftAppSettingsRepository(db)
          .writeJson(balancesRepairKey, {'version': 0});
      await repairBalancesOnce(db, readers: 'next');
      expect(await rows(), hasLength(2));
    });

    test('a statement\'s payment the person removed before the update stays '
        'removed', () async {
      await importStatement();
      await JournalRepository(db).sync();
      // The person removed the payment: the journal shows it was there.
      await (db.delete(db.transactions)..where(
            (t) => t.direction.equalsValue(TransactionDirection.outflow),
          ))
          .go();
      await JournalRepository(db).sync();

      await repairBalancesOnce(db);
      expect(await rows(), hasLength(2));
    });
  });
}
