// Money in another currency than its account's, or than the one the person
// counts in: a card payment in dollars on a shilling account, the statement
// that lists it in shillings, and accounts held in another currency than
// the base. Each account shows and checks what its messages state, in its
// own currency; spending and income count each payment at the rates of its
// day (decision 0014); and the books balance, read in the base too.
//
// Synthetic data only: made-up names, numbers, messages and rates.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/money/exchange_rates.dart';
import 'package:pesaclarity/src/core/money/money.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repair.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/rate_history_repository.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/statement_imports_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/books/books.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_totals.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/balances/application/balances_providers.dart';
import 'package:pesaclarity/src/features/currency/application/currency_controller.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:pesaclarity/src/features/statements/application/statement_importer.dart';
import 'package:ujumbe/ujumbe.dart';

import '../domain/fixtures.dart';
import '../helpers/statement_samples.dart';
import '../helpers/test_app.dart';

int usd(int dollars, [int cents = 0]) => dollars * 100 + cents;

void main() {
  late AppDatabase db;

  setUp(() {
    db = openTestDatabase();
    addTearDown(() => BaseCurrency.code = 'KES');
  });

  Future<void> keepRate(int month, int day, double usdInShillings) =>
      DriftRateHistoryRepository(db).keep(
        CalendarDate(2026, month, day),
        ExchangeRates(
          base: 'KES',
          rates: {'KES': 1, 'USD': 1 / usdInShillings},
          fetchedAt: eat(2026, month, day, 7),
        ),
      );

  Future<void> countIn(String base) => DriftAppSettingsRepository(
    db,
  ).writeJson(CurrencyController.settingsKey, {'base': base, 'chosen': true});

  /// The Balances screen's accounts at [now].
  Future<BalancesOverview> balancesAt(DateTime now) async {
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    await c.read(currencyControllerProvider.future);
    return c.read(balancesOverviewProvider.future);
  }

  /// [messages] read one by one from [sender], as they arrive on a phone.
  Future<void> receive(
    String sender,
    String institution,
    List<(String, DateTime)> messages,
  ) async {
    final converter = await CurrencyController.storedConverter(db);
    final ingestor = SmsIngestor(
      accounts: DriftAccountsRepository(db, converter: converter),
      transactions: DriftTransactionsRepository(db, converter: converter),
      reviewInbox: DriftReviewInboxRepository(db),
      parse: (packs, messages) async => parseAll(packs, messages),
    );
    final packs = [
      institutionCatalogue.singleWhere((i) => i.id == institution),
    ];
    for (final (body, at) in messages) {
      await ingestor.ingest([
        SmsMessage(sender: sender, body: body, receivedAt: at),
      ], packs);
    }
  }

  /// What `[from, to)` counted, by the journal, in [base].
  Future<LedgerTotals> totals(
    DateTime from,
    DateTime to, {
    String base = 'KES',
  }) async {
    final converter = await CurrencyController.storedConverter(db);
    return LedgerTotals.of(
      await DriftTransactionsRepository(
        db,
        converter: converter,
      ).ledgerEntries(from: DateTime.utc(1970), to: DateTime.utc(9999)),
      from: from,
      to: to,
      currency: base,
      journal: await JournalRepository(db).read(converter: converter),
    );
  }

  /// Every stored entry sums to zero in each currency, and every entry read
  /// in the base, what it holds in another currency included, sums to zero
  /// there: debits equal credits.
  Future<void> expectBooksBalance() async {
    final journal = JournalRepository(db);
    expect(await journal.unbalanced(), isEmpty);
    final converter = await CurrencyController.storedConverter(db);
    for (final live in [false, true]) {
      final books = Books.of(
        const [],
        accounts: await DriftAccountsRepository(
          db,
          converter: converter,
        ).openings(),
        categories: const {},
        journal: await journal.entries(converter: converter, live: live),
      );
      expect(books.unbalanced, isEmpty);
      expect(
        books
            .trialBalance(currency: converter.base)
            .values
            .fold(0, (sum, v) => sum + v),
        0,
      );
    }
  }

  Future<int> account(String name, String currency, int opening) => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: name,
          type: AccountType.bank,
          currency: Value(currency),
          openingBalanceMinor: Value(opening),
          openingDate: eat(2026, 11, 1, 0),
          institutionId: const Value('kcb'),
        ),
      );

  var n = 0;
  TransactionsCompanion tx(
    int accountId,
    DateTime at,
    int amount, {
    String currency = 'KES',
    bool inflow = false,
    int? balance,
    String? receipt,
    TransactionSource source = TransactionSource.sms,
  }) => TransactionsCompanion.insert(
    accountId: accountId,
    occurredAt: at,
    amountMinor: amount,
    currency: Value(currency),
    direction: inflow
        ? TransactionDirection.inflow
        : TransactionDirection.outflow,
    kind: const Value(TransactionKind.bank),
    source: source,
    receiptNo: Value(receipt),
    messageHash: Value('message-${n++}'),
    dedupeKey: Value('key-${n++}'),
    balanceAfterMinor: Value(balance),
  );

  /// A KCB statement for November with only dates, read from [lines]:
  /// (day, amount, balance, reference).
  StatementImporter kcbStatement(
    List<(int, int, int, String)> lines, {
    required int opening,
    required int closing,
    required CurrencyConverter converter,
  }) => StatementImporter(
    extractor: FakePdfTextExtractor({'kcb': mpesaStatementPages()}),
    read: (_) async => StatementRead(
      institutionId: 'kcb',
      periodStart: DateTime.utc(2026, 11),
      periodEnd: DateTime.utc(2026, 11, 30),
      transactions: [
        for (final (day, amount, balance, ref) in lines)
          ParsedTransaction(
            packId: 'kcb_statement',
            packVersion: '0.1.0',
            ruleId: 'card',
            type: TransactionType.bank,
            direction: Direction.outgoing,
            amountMinor: amount,
            currency: 'KES',
            // Midnight in East Africa Time: the statement prints dates only.
            time: DateTime.utc(2026, 11, day - 1, 21),
            timeFromMessage: true,
            rawHash: 'statement-$ref',
            balanceMinor: balance,
            receipt: ref,
          ),
      ],
      openingBalanceMinor: opening,
      closingBalanceMinor: closing,
      unreadCount: 0,
      datesOnly: true,
      utcOffset: const Duration(hours: 3),
    ),
    accounts: DriftAccountsRepository(db, converter: converter),
    transactions: DriftTransactionsRepository(db, converter: converter),
    imports: DriftStatementImportsRepository(db),
    institutions: institutionCatalogue,
    now: () => DateTime.utc(2026, 12, 1, 9),
    converter: converter,
  );

  group('a card payment in dollars on a shilling account', () {
    test("comes off once: the balance is the next message's, and it "
        'matches', () async {
      // KCB says KES 20,000.00 is available; USD 10.00 goes on the card and
      // KCB takes KES 1,290.00 for it; after KES 200 more, KCB says KES
      // 18,510.00 is left.
      await keepRate(10, 20, 129);
      await receive('KCB', 'kcb', [
        (
          'Dear JANE DOE, your KCB A/C 123***890 has been credited with KES '
              '5,000.00 from EXAMPLE EMPLOYER on 20/10/2026 at 9:00 AM. Ref: '
              'FT0000000001. Avail Bal KES 20,000.00',
          DateTime.utc(2026, 10, 20, 6, 0, 30),
        ),
        (
          'USD 10.00 transaction made on KCB card 4111***0007 at '
              'example-store.co on 22/10/2026 21:05pm, Avail balance KES '
              '18,710.00 Enquiries call +254700000000.',
          DateTime.utc(2026, 10, 22, 18, 6),
        ),
        (
          'Dear Customer, your acc 1234567890 has been debited KES 1,290.00 '
              'Card Purchase at KCB DATA PROCESSING CENTRE at 21:06:10 on 22 '
              'OCT 2026. For any queries call KCB on  +254700000000',
          DateTime.utc(2026, 10, 22, 18, 7),
        ),
        (
          'Dear JANE DOE, your KCB A/C 123***890 has been debited with KES '
              '200.00 to EXAMPLE SHOP on 23/10/2026 at 10:00 AM. Ref: '
              'FT0000000002. Avail Bal KES 18,510.00',
          DateTime.utc(2026, 10, 23, 7, 0, 30),
        ),
      ]);
      // The card payment and KCB's debit for it are one transaction, in
      // dollars, with the rate KCB took.
      final rows = await db.select(db.transactions).get();
      expect(rows, hasLength(3));
      final card = rows.singleWhere((r) => r.currency == 'USD');
      expect((card.amountMinor, card.fxRateCurrency), (usd(10), 'KES'));

      // KCB prints only available balances, never checkpoints: its records
      // walk from an opening nobody knows, so it shows as unknown. They
      // still move as its available balance does: KES 20,000 after the
      // salary, KES 18,510 at the end, KES 1,490 less, give or take the
      // rounding cent, so the card payment came off once.
      final kcb = (await balancesAt(eat(2026, 10, 24))).accounts.single;
      expect(kcb.unknown, isTrue);
      expect(kcb.heldMinor, kes(5000) - kes(1490) + 1);
      expect(kcb.check.status, BalanceStatus.notReported);
      expect(kcb.check.gaps, isEmpty);

      // October's spending counts it once, at what KCB took. The rate is
      // kept in millionths (one shilling bought USD 0.007752), which gives
      // back KES 1,289.99.
      final october = await totals(eat(2026, 10, 1, 0), eat(2026, 11, 1, 0));
      expect(october.spendingMinor, kes(1290 + 200) - 1);

      // The journal: spending in dollars, and KCB moved in shillings
      // against Currency exchange, so nothing in dollars is left on KCB.
      // With no checkpoint, KCB holds what its records add up to, and no
      // balance leaves a gap open.
      final journal = JournalRepository(db);
      final stored = await journal.balances();
      expect(stored[(BookAccount.money(card.accountId), 'USD')] ?? 0, 0);
      expect(
        stored[(BookAccount.money(card.accountId), 'KES')],
        kes(5000) - kes(1490) + 1,
      );
      expect(stored[(BookAccount.currencyExchange, 'USD')], -usd(10));
      expect(stored[(BookAccount.currencyExchange, 'KES')], kes(1290) - 1);
      expect(await journal.openGaps(), isEmpty);
      await expectBooksBalance();
    });

    test("with only its own message, at the day's rate", () async {
      await keepRate(11, 10, 130);
      final converter = await CurrencyController.storedConverter(db);
      final transactions = DriftTransactionsRepository(
        db,
        converter: converter,
      );
      final kcb = await account('KCB', 'KES', kes(20000));
      await transactions.addNew([
        tx(kcb, eat(2026, 11, 9), kes(500), inflow: true, balance: kes(20000)),
      ]);
      await transactions.addNew([
        tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD'),
      ]);
      // 20,000 less USD 10.00 at 130 (1,300) less 200.
      await transactions.addNew([
        tx(kcb, eat(2026, 11, 11), kes(200), balance: kes(18500)),
      ]);

      final shown = (await balancesAt(eat(2026, 11, 12))).accounts.single;
      expect(shown.heldMinor, kes(18500));
      expect(shown.check.status, BalanceStatus.matches);
      expect(await JournalRepository(db).openGaps(), isEmpty);
      final november = await totals(eat(2026, 11, 1, 0), eat(2026, 12, 1, 0));
      expect(november.spendingMinor, kes(1300 + 200));
      await expectBooksBalance();
    });

    test('a statement that lists it in shillings adds only what the '
        'messages missed', () async {
      await keepRate(11, 10, 130);
      final converter = await CurrencyController.storedConverter(db);
      final kcb = await account('KCB', 'KES', kes(20000));
      await DriftTransactionsRepository(
        db,
        converter: converter,
      ).addNew([tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD')]);

      final outcome = await kcbStatement(
        [
          (10, kes(1300), kes(18700), 'FT26314AAAA1'),
          (11, kes(200), kes(18500), 'FT26315AAAA2'),
        ],
        opening: kes(20000),
        closing: kes(18500),
        converter: converter,
      ).importPdf(fakePdf('kcb'));
      final summary = (outcome as StatementImported).summary;
      expect((summary.addedCount, summary.duplicateCount), (1, 1));
      expect(summary.gapMinor, 0);

      final shown = (await balancesAt(eat(2026, 12, 1, 9))).accounts.single;
      expect(shown.heldMinor, kes(18500));
      expect(shown.check.gaps, isEmpty);
      final november = await totals(eat(2026, 11, 1, 0), eat(2026, 12, 1, 0));
      expect(november.spendingMinor, kes(1300 + 200));
      await expectBooksBalance();
    });

    test('a statement line for what the bank took becomes the rate the '
        'person got', () async {
      // The day's rate gives KES 1,300 for USD 10.00; the bank took 1,250.
      await keepRate(11, 10, 130);
      final converter = await CurrencyController.storedConverter(db);
      final kcb = await account('KCB', 'KES', kes(20000));
      await DriftTransactionsRepository(
        db,
        converter: converter,
      ).addNew([tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD')]);

      final outcome = await kcbStatement(
        [
          (10, kes(1250), kes(18750), 'FT26314AAAA1'),
          (11, kes(200), kes(18550), 'FT26315AAAA2'),
        ],
        opening: kes(20000),
        closing: kes(18550),
        converter: converter,
      ).importPdf(fakePdf('kcb'));
      final summary = (outcome as StatementImported).summary;
      expect((summary.addedCount, summary.duplicateCount), (1, 1));
      expect(summary.gapMinor, 0);
      final card = await (db.select(
        db.transactions,
      )..where((t) => t.currency.equals('USD'))).getSingle();
      // One shilling bought USD 0.008.
      expect((card.fxRateCurrency, card.fxRateMicros), ('KES', 8000));

      final shown = (await balancesAt(eat(2026, 12, 1, 9))).accounts.single;
      expect(shown.heldMinor, kes(18550));
      expect(shown.check.gaps, isEmpty);
      final november = await totals(eat(2026, 11, 1, 0), eat(2026, 12, 1, 0));
      expect(november.spendingMinor, kes(1250 + 200));
      await expectBooksBalance();
    });

    test('with a purchase in shillings that day as close, the statement '
        'matches neither and sets no rate', () async {
      // The day's rate gives KES 1,300 for USD 10.00. The bank took 1,360
      // for it; a purchase of 1,250 that day is closer to 1,300.
      await keepRate(11, 10, 130);
      final converter = await CurrencyController.storedConverter(db);
      final kcb = await account('KCB', 'KES', kes(20000));
      await DriftTransactionsRepository(
        db,
        converter: converter,
      ).addNew([tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD')]);

      final outcome = await kcbStatement(
        [
          (10, kes(1250), kes(18750), 'FT26314AAAA1'),
          (10, kes(1360), kes(17390), 'FT26314AAAA2'),
        ],
        opening: kes(20000),
        closing: kes(17390),
        converter: converter,
      ).importPdf(fakePdf('kcb'));
      final summary = (outcome as StatementImported).summary;
      expect((summary.addedCount, summary.duplicateCount), (2, 0));
      final card = await (db.select(
        db.transactions,
      )..where((t) => t.currency.equals('USD'))).getSingle();
      expect(card.fxRateMicros, isNull);
    });
  });

  group('an account in another currency than the one the person counts '
      'in', () {
    test('counting in USD, an M-Pesa that is empty holds nothing, with no '
        'gap', () async {
      // KES 130,000 in on 10 Nov (USD 1 = KES 130), all of it out on 20 Nov
      // (USD 1 = KES 140).
      await countIn('USD');
      await keepRate(11, 10, 130);
      await keepRate(11, 20, 140);
      await receive('MPESA', 'mpesa', [
        (
          'TKA0000101 Confirmed.You have received Ksh130,000.00 from JOHN '
              'KAMAU 0700***002 on 10/11/26 at 9:00 AM  New M-PESA balance is '
              'Ksh130,000.00.',
          DateTime.utc(2026, 11, 10, 6, 0, 4),
        ),
        (
          'TKA0000102 Confirmed. Ksh130,000.00 paid to EXAMPLE MOTORS. on '
              '20/11/26 at 1:40 PM.New M-PESA balance is Ksh0.00. Transaction '
              'cost, Ksh0.00. Amount you can transact within the day is '
              '369,500.00.',
          DateTime.utc(2026, 11, 20, 10, 40, 5),
        ),
      ]);

      final overview = await balancesAt(eat(2026, 11, 21));
      final mpesa = overview.accounts.single;
      expect((mpesa.heldMinor, mpesa.opening.currency), (0, 'KES'));
      expect(mpesa.check.status, BalanceStatus.matches);
      expect(mpesa.check.gaps, isEmpty);
      expect(mpesa.inBaseMinor, 0);
      expect(overview.totalMinor('USD'), 0);

      // Each at the rates of its day: the payment is USD 928.57 of
      // spending, and the money in from someone not named yet waits in Not
      // yet sorted as USD 1,000.00.
      final november = await totals(
        eat(2026, 11, 1, 0),
        eat(2026, 12, 1, 0),
        base: 'USD',
      );
      expect(november.spendingMinor, usd(928, 57));
      final converter = await CurrencyController.storedConverter(db);
      final inBase = await JournalRepository(db).read(converter: converter);
      expect(
        inBase.balanceOf(BookAccount.notYetSorted, currency: 'USD'),
        usd(1000),
      );
      // The shillings lost USD 71.43 in dollars while M-Pesa held them: a
      // move in value, in Currency exchange, not money on M-Pesa.
      expect(
        inBase.balanceOf(BookAccount.currencyExchange, currency: 'USD'),
        usd(71, 43),
      );
      await expectBooksBalance();
    });

    test(
      'counting in KES, a dollar account shows and checks its dollars',
      () async {
        // USD 1,000 in on 10 Nov (USD 1 = KES 130), USD 10 out on 20 Nov
        // (USD 1 = KES 140); KCB says USD 990.00.
        await keepRate(11, 10, 130);
        await keepRate(11, 20, 140);
        await receive('KCB', 'kcb', [
          (
            'Dear Customer, USD 1,000.00 has been credited to your account '
                '****0002 on 10/11/2026 at 10:15. Transaction Ref: '
                'KCB0000000008. Your available balance is USD 1,000.00.',
            DateTime.utc(2026, 11, 10, 7, 15, 30),
          ),
          (
            'Dear Customer, USD 10.00 has been debited from your account '
                '****0002 on 20/11/2026 at 10:15. Transaction Ref: '
                'KCB0000000009. Your available balance is USD 990.00.',
            DateTime.utc(2026, 11, 20, 7, 15, 30),
          ),
        ]);

        final overview = await balancesAt(eat(2026, 11, 21));
        final dollars = overview.accounts.single;
        expect(dollars.account.currency, 'USD');
        expect(
          (dollars.heldMinor, dollars.opening.currency),
          (usd(990), 'USD'),
        );
        // Its messages print only available balances, never checkpoints:
        // its dollars are what its records add up to, and it shows as
        // unknown until the person sets it.
        expect(dollars.check.status, BalanceStatus.notReported);
        expect(dollars.check.gaps, isEmpty);
        expect(dollars.unknown, isTrue);
        // In shillings, the dollars it holds at the rate they came in at.
        expect(dollars.inBaseMinor, kes(990 * 130));
        // Unknown, so the total leaves it out.
        expect(overview.totalMinor('KES'), 0);

        // The USD 10.00 out is spending at its day's rate.
        final november = await totals(eat(2026, 11, 1, 0), eat(2026, 12, 1, 0));
        expect(november.spendingMinor, kes(1400));
        await expectBooksBalance();
      },
    );
  });

  group('data already on phones', () {
    test('a card payment the journal took off twice comes off once after '
        'the update', () async {
      final kcb = await account('KCB', 'KES', kes(20000));
      final transactions = DriftTransactionsRepository(db);
      await transactions.addNew([
        tx(kcb, eat(2026, 11, 9), kes(500), inflow: true, balance: kes(20000)),
        tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD'),
        tx(kcb, eat(2026, 11, 11), kes(200), balance: kes(18500)),
      ]);
      // The journal as earlier versions posted it, which never read a
      // payment in another currency in its account's: the dollars on KCB,
      // and the shillings they took as a gap in Not yet sorted.
      final before = JournalRepository(db);
      await before.sync();
      await keepRate(11, 10, 130);
      final settings = DriftAppSettingsRepository(db);
      await settings.writeJson('journal.exchangeRates', {
        'signature': await CurrencyController.storedRatesSignature(db),
      });
      expect(await db.select(db.journalDirty).get(), isEmpty);
      final old = await before.balances();
      expect(old[(BookAccount.money(kcb), 'USD')], -usd(10));
      expect(old[(BookAccount.money(kcb), 'KES')], kes(18500));

      // The update reposts KCB once, from the same records.
      final journal = JournalRepository(db);
      final converter = await CurrencyController.storedConverter(db);
      final inBase = await journal.read(converter: converter);
      final opening = (await DriftAccountsRepository(
        db,
        converter: converter,
      ).openings()).single;
      expect(inBase.heldAt(opening, at: eat(2026, 12, 1, 0)), kes(18500));
      expect(await journal.openGaps(), isEmpty);
      final stored = await journal.balances();
      expect(stored[(BookAccount.money(kcb), 'USD')] ?? 0, 0);
      // What was posted before is reversed, never edited.
      final reversals = await (db.select(
        db.journalEntries,
      )..where((j) => j.reverses.isNotNull())).get();
      expect(reversals, isNotEmpty);
      expect((await journal.sync()).changed, isFalse);
      await expectBooksBalance();
    });

    test('a statement line stored beside the card payment it repeats is '
        'merged once', () async {
      await keepRate(11, 10, 130);
      final kcb = await account('KCB', 'KES', kes(20000));
      // As earlier versions stored them: the card payment from its
      // message, and both of the statement's lines, the card payment's in
      // shillings among them.
      await DriftTransactionsRepository(db).addNew([
        tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD'),
        tx(
          kcb,
          DateTime.utc(2026, 11, 9, 21),
          kes(1300),
          balance: kes(18700),
          receipt: 'FT26314AAAA1',
          source: TransactionSource.statement,
        ),
        tx(
          kcb,
          DateTime.utc(2026, 11, 10, 21),
          kes(200),
          balance: kes(18500),
          receipt: 'FT26315AAAA2',
          source: TransactionSource.statement,
        ),
      ]);
      final settings = DriftAppSettingsRepository(db);
      await settings.writeJson(balancesRepairKey, {'version': 4});
      final month = (eat(2026, 11, 1, 0), eat(2026, 12, 1, 0));
      expect((await totals(month.$1, month.$2)).spendingMinor, kes(2800));

      final repaired = await repairBalancesOnce(db);
      expect(repaired!.copies, 1);
      final rows = await db.select(db.transactions).get();
      expect(
        [for (final r in rows) (r.amountMinor, r.currency)],
        [(usd(10), 'USD'), (kes(200), 'KES')],
      );
      expect((await totals(month.$1, month.$2)).spendingMinor, kes(1500));
      final shown = (await balancesAt(eat(2026, 12, 1, 9))).accounts.single;
      expect(shown.heldMinor, kes(18500));
      expect(shown.check.gaps, isEmpty);
      expect(await repairBalancesOnce(db), isNull);
      await expectBooksBalance();
    });

    test('the merge runs once: a later reader update leaves a purchase in '
        'shillings beside the card payment', () async {
      await keepRate(11, 10, 129);
      final settings = DriftAppSettingsRepository(db);
      await settings.writeJson(balancesRepairKey, {'version': 4});
      // The first start after the update: nothing to merge yet.
      await repairBalancesOnce(db, readers: '0.4.0 kcb@0.4.2');
      final kcb = await account('KCB', 'KES', kes(20000));
      // Then, as this version stores them: the card payment, whose own line
      // a statement matched (the KES 1,290 it took is its rate), and a real
      // purchase of KES 1,250 that day that only the statement lists.
      await db
          .into(db.transactions)
          .insert(
            tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD').copyWith(
              fxRateCurrency: const Value('KES'),
              fxRateMicros: Value((10 / 1290 * 1e6).round()),
            ),
          );
      await db
          .into(db.transactions)
          .insert(
            tx(
              kcb,
              DateTime.utc(2026, 11, 9, 21),
              kes(1250),
              receipt: 'FT26314BBBB9',
              source: TransactionSource.statement,
            ),
          );

      // A reader update runs the repair again.
      expect(
        await repairBalancesOnce(db, readers: '0.4.0 kcb@0.4.3'),
        isNotNull,
      );
      expect(await db.select(db.transactions).get(), hasLength(2));
    });

    test('a statement line with a time, or one of two that could be it, is '
        'not merged into a card payment', () async {
      await keepRate(11, 10, 129);
      final kcb = await account('KCB', 'KES', kes(20000));
      final other = await account('KCB 2', 'KES', kes(20000));
      await DriftTransactionsRepository(db).addNew([
        tx(kcb, eat(2026, 11, 10, 9), usd(10), currency: 'USD'),
        // A purchase at 22:00 the evening before, printed with its time.
        tx(
          kcb,
          eat(2026, 11, 9, 22),
          kes(1300),
          receipt: 'FT26313CCCC1',
          source: TransactionSource.statement,
        ),
        tx(other, eat(2026, 11, 10, 9), usd(10), currency: 'USD'),
        // Two lines on the day, either of which could be it.
        tx(
          other,
          DateTime.utc(2026, 11, 9, 21),
          kes(1250),
          receipt: 'FT26314DDDD1',
          source: TransactionSource.statement,
        ),
        tx(
          other,
          DateTime.utc(2026, 11, 9, 21),
          kes(1320),
          receipt: 'FT26314DDDD2',
          source: TransactionSource.statement,
        ),
      ]);
      await DriftAppSettingsRepository(db)
          .writeJson(balancesRepairKey, {'version': 4});

      expect((await repairBalancesOnce(db))!.copies, 0);
      expect(await db.select(db.transactions).get(), hasLength(5));
    });

    test('a dollar account needs nothing stored put right', () async {
      await keepRate(11, 10, 130);
      await keepRate(11, 20, 140);
      final dollars = await account('KCB USD', 'USD', 0);
      await DriftTransactionsRepository(db).addNew([
        tx(
          dollars,
          eat(2026, 11, 10),
          usd(1000),
          currency: 'USD',
          inflow: true,
          balance: usd(1000),
        ),
        tx(
          dollars,
          eat(2026, 11, 20),
          usd(10),
          currency: 'USD',
          balance: 99000,
        ),
      ]);
      final journal = JournalRepository(db);
      await journal.sync();
      // The stored journal is what the new rules post: it is only read
      // differently.
      expect((await journal.rebuild()).changed, isFalse);
      final shown = (await balancesAt(eat(2026, 11, 21))).accounts.single;
      expect((shown.heldMinor, shown.opening.currency), (usd(990), 'USD'));
      expect(shown.check.gaps, isEmpty);
    });
  });
}
