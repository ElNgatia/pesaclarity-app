import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repair.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_reads_repository.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/domain/ledger/not_yet_sorted.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/balances/application/balances_providers.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../domain/fixtures.dart';
import '../../helpers/test_app.dart';

// M-Pesa takes back money that came in by mistake, and gives back a
// payment it reversed; each reversal names the code of the payment it
// takes back (synthetic messages).
SmsMessage _m(String body, DateTime at) =>
    SmsMessage(sender: 'MPESA', body: body, receivedAt: at);

final _mistake = _m(
  'TKB0000001 Confirmed.You have received Ksh5,000.00 from PETER STRANGER '
  '0700***009 on 10/11/26 at 10:00 AM  New M-PESA balance is Ksh6,000.00.',
  DateTime.utc(2026, 11, 10, 7, 0, 4),
);
final _takenBack = _m(
  'TKB0000002 Confirmed. Reversal of transaction TKB0000001 has been '
  'successfully reversed  on 10/11/26  at 11:00 AM and Ksh5,000.00 is '
  'debited from your M-PESA account. New M-PESA account balance is '
  'Ksh1,000.00.',
  DateTime.utc(2026, 11, 10, 8, 0, 4),
);

void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  late SmsIngestor ingestor;
  final mpesa = [institutionCatalogue.singleWhere((i) => i.id == 'mpesa')];
  final end = eat(2026, 12, 1, 0);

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

  Future<({int income, int moneyIn, int waiting, int unsorted})>
  november() async {
    final journal = await JournalRepository(db, clock: () => end).read();
    final entries = await transactions.ledgerEntries(
      from: DateTime.utc(1970),
      to: DateTime.utc(9999),
    );
    final totals = LedgerTotals.of(
      entries,
      from: eat(2026, 11, 1, 0),
      to: end,
      journal: journal,
    );
    return (
      income: totals.incomeMinor,
      moneyIn: totals.moneyInMinor,
      waiting: NotYetSorted.of(entries, const []).amountMinor,
      unsorted: journal.balanceOf(BookAccount.notYetSorted, currency: 'KES'),
    );
  }

  test('money received by mistake and taken back counts as nothing', () async {
    await ingestor.ingest([_mistake, _takenBack], mpesa);

    expect(await november(), (income: 0, moneyIn: 0, waiting: 0, unsorted: 0));
    final reversal = (await db.select(db.transactions).get()).singleWhere(
      (r) => r.kind == TransactionKind.reversal,
    );
    expect(reversal.linkedReceiptNo, 'TKB0000001');
  });

  test('read before the reversal named its payment, it does once its '
      'message is read again', () async {
    await ingestor.ingest([_mistake, _takenBack], mpesa);
    // As an earlier version stored it: the code it takes back not kept.
    await (db.update(db.transactions)
          ..where((t) => t.kind.equalsValue(TransactionKind.reversal)))
        .write(const TransactionsCompanion(linkedReceiptNo: Value(null)));
    expect((await november()).waiting, kes(5000));

    await ingestor.ingest([_mistake, _takenBack], mpesa, again: true);

    expect(await november(), (income: 0, moneyIn: 0, waiting: 0, unsorted: 0));
  });

  test('the journal an earlier version posted is posted again once after '
      'the update', () async {
    await ingestor.ingest([_mistake, _takenBack], mpesa);
    // The journal as an earlier version left it: posted without the tie,
    // and nothing in the records changed since.
    await (db.update(db.transactions)
          ..where((t) => t.kind.equalsValue(TransactionKind.reversal)))
        .write(const TransactionsCompanion(linkedReceiptNo: Value(null)));
    await JournalRepository(db).sync();
    await (db.update(
      db.transactions,
    )..where((t) => t.kind.equalsValue(TransactionKind.reversal))).write(
      const TransactionsCompanion(linkedReceiptNo: Value('TKB0000001')),
    );
    await db.delete(db.journalDirty).go();
    expect((await november()).unsorted, kes(5000));

    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(c.dispose);
    // The repair on update ran already for these readers.
    await DriftAppSettingsRepository(db).writeJson(balancesRepairKey, {
      'version': balancesRepairVersion,
      'readers': c.read(readersVersionProvider),
    });
    await c.read(pairHistoryOnceProvider.future);

    expect((await november()).unsorted, 0);
  });

  test('a reversal whose payment is not in the records still takes money '
      'back as before', () async {
    await ingestor.ingest([_takenBack], mpesa);

    expect((await november()).income, -kes(5000));
  });
}
