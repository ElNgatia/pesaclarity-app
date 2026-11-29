import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/balances_repository.dart';
import 'package:pesaclarity/src/data/repositories/correction_repair.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/message_reads_repository.dart';
import 'package:pesaclarity/src/data/repositories/review_inbox_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/books/journal.dart';
import 'package:pesaclarity/src/domain/ledger/balance_check.dart';
import 'package:pesaclarity/src/features/accounts/domain/institution.dart';
import 'package:pesaclarity/src/features/balances/presentation/balance_check_screen.dart';
import 'package:pesaclarity/src/features/sms/application/sms_ingestor.dart';
import 'package:pesaclarity/src/features/spaces/application/business_setup_providers.dart';
import 'package:ujumbe/ujumbe.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

// Cash the person typed in, and corrections they record (synthetic
// messages).
void main() {
  late AppDatabase db;
  late DriftTransactionsRepository transactions;
  final end = eat(2026, 12, 1, 0);

  setUp(() {
    db = openTestDatabase();
    transactions = DriftTransactionsRepository(db);
  });

  Future<void> withdraw() =>
      SmsIngestor(
        accounts: DriftAccountsRepository(db),
        transactions: transactions,
        reviewInbox: DriftReviewInboxRepository(db),
        reads: MessageReadsRepository(db),
        parse: (packs, messages) async => parseAll(packs, messages),
      ).ingest([
        SmsMessage(
          sender: 'MPESA',
          body:
              'TKC0000001 Confirmed.on 5/11/26 at 10:00 AMWithdraw Ksh10,000.00 '
              'from 123456 - EXAMPLE AGENT SHOP New M-PESA balance is '
              'Ksh20,000.00. Transaction cost, Ksh115.00. Amount you can transact '
              'within the day is 489,885.00.',
          receivedAt: DateTime.utc(2026, 11, 5, 7, 0, 4),
        ),
      ], institutionCatalogue);

  // Where the books keep a gap: Not yet sorted until the person says what
  // it was, Balance corrections once they say it was a correction.
  Future<({int notYetSorted, int corrections})> books() async {
    final entries = await JournalRepository(db, clock: () => end).entries();
    int at(BookAccount a) =>
        journalBalance(entries, a, currency: 'KES', at: end);
    return (
      notYetSorted: at(BookAccount.notYetSorted),
      corrections: at(BookAccount.balanceCorrections),
    );
  }

  Future<(int, DateTime)> cashNow(int id) async {
    final opening = (await DriftAccountsRepository(
      db,
    ).openings()).singleWhere((o) => o.id == id);
    final journal = await JournalRepository(db, clock: () => end).read();
    return (journal.heldAt(opening, at: end), opening.openingDate.toUtc());
  }

  test('cash typed in with a balance keeps it when an older agent withdrawal '
      'is read', () async {
    final cash = await DriftBalancesRepository(db).addAccount(
      name: 'Cash',
      type: AccountType.cash,
      currency: 'KES',
      balanceMinor: kes(2000),
      at: eat(2026, 11, 20),
    );

    await withdraw();

    expect(await cashNow(cash), (kes(2000), eat(2026, 11, 20)));
  });

  test('a drawer float a business started with keeps its date too', () async {
    var now = eat(2026, 11, 20, 8);
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    await c.read(businessSetupProvider.future);
    await c
        .read(businessSetupProvider.notifier)
        .startRecords(cashMinor: kes(2000), accounts: const {});
    now = eat(2026, 11, 20);

    await withdraw();

    final cash = await (db.select(
      db.accounts,
    )..where((a) => a.type.equalsValue(AccountType.cash))).getSingle();
    expect(await cashNow(cash.id), (kes(2000), eat(2026, 11, 20, 0)));
  });

  test('cash in hand made for an agent withdrawal opens with it', () async {
    await withdraw();

    final cash = await (db.select(
      db.accounts,
    )..where((a) => a.type.equalsValue(AccountType.cash))).getSingle();
    expect(await cashNow(cash.id), (kes(10000), DateTime.utc(2026, 11, 5, 7)));
  });

  test('"It\'s just a correction" closes a gap between two balances printed '
      'in the same minute', () async {
    final mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    var n = 0;
    TransactionsCompanion message(
      DateTime at,
      int amount,
      int balance, {
      bool inflow = false,
    }) => TransactionsCompanion.insert(
      accountId: mpesa,
      occurredAt: at,
      amountMinor: amount,
      direction: inflow
          ? TransactionDirection.inflow
          : TransactionDirection.outflow,
      kind: Value(inflow ? TransactionKind.received : TransactionKind.till),
      source: TransactionSource.sms,
      dedupeKey: Value('key-${n++}'),
      messageHash: Value('message-$n'),
      balanceAfterMinor: Value(balance),
    );
    await transactions.addNew([
      message(eat(2026, 11, 10, 10, 5), kes(1000), kes(1000), inflow: true),
      // KES 100 paid, and the balance is 200 lower than it should be.
      message(eat(2026, 11, 10, 10, 5), kes(100), kes(700)),
    ]);
    Future<AccountCheck> check() async => checkAccount(
      (await DriftAccountsRepository(db).openings()).single,
      await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
      ),
    );
    final gap = (await check()).gaps.single;

    await recordGapCorrection(DriftBalancesRepository(db), gap, 'KES');
    await transactions.addNew([
      message(eat(2026, 11, 10, 11), kes(50), kes(650)),
    ]);

    final after = await check();
    expect(after.gaps, isEmpty);
    expect(after.status, BalanceStatus.matches);
    final opening = (await DriftAccountsRepository(db).openings()).single;
    final journal = await JournalRepository(db, clock: () => end).read();
    expect(journal.walletAt(opening, at: end), kes(650));
    // The 200 is a correction in the books too, as it is for a gap with
    // time between its balances: only the money in waits for a name.
    expect(await books(), (notYetSorted: kes(1000), corrections: -kes(200)));
  });

  test('a correction an earlier version recorded between two balances of '
      'one minute closes its gap after the update', () async {
    final mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    var n = 0;
    TransactionsCompanion message(
      DateTime at,
      int amount,
      int balance, {
      bool inflow = false,
    }) => TransactionsCompanion.insert(
      accountId: mpesa,
      occurredAt: at,
      amountMinor: amount,
      direction: inflow
          ? TransactionDirection.inflow
          : TransactionDirection.outflow,
      kind: Value(inflow ? TransactionKind.received : TransactionKind.till),
      source: TransactionSource.sms,
      dedupeKey: Value('key-${n++}'),
      messageHash: Value('message-$n'),
      balanceAfterMinor: Value(balance),
    );
    final minute = eat(2026, 11, 10, 10, 5);
    await transactions.addNew([
      message(minute, kes(1000), kes(1000), inflow: true),
      message(minute, kes(100), kes(700)),
    ]);
    // As the earlier version recorded "It's just a correction": at the time
    // of both balances, stating none.
    await DriftBalancesRepository(db).addGapCorrection(
      mpesa,
      differenceMinor: -kes(200),
      at: minute,
      currency: 'KES',
    );
    await transactions.addNew([
      message(eat(2026, 11, 10, 11), kes(50), kes(650)),
    ]);
    Future<AccountCheck> check() async => checkAccount(
      (await DriftAccountsRepository(db).openings()).single,
      await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
      ),
    );
    expect((await check()).gaps, hasLength(2));

    expect(await stateSameMinuteCorrectionsOnce(db), 1);
    expect(await stateSameMinuteCorrectionsOnce(db), isNull);

    expect((await check()).gaps, isEmpty);
    await JournalRepository.markForRebuild(db);
    expect(await books(), (notYetSorted: kes(1000), corrections: -kes(200)));
  });

  test('of three balances printed in one minute, the repair takes the later '
      'balance of the gap, or leaves the correction', () async {
    Future<(int, int)> setUpMinute({required bool gapFirst}) async {
      final account = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa ${gapFirst ? 1 : 2}',
              type: AccountType.mpesa,
              openingDate: eat(2026, 11, 1, 0),
              institutionId: const Value('mpesa'),
            ),
          );
      final minute = eat(2026, 11, 10, 10, 5);
      var n = 0;
      TransactionsCompanion message(int amount, int balance, {bool? inflow}) =>
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: minute,
            amountMinor: amount,
            direction: inflow ?? false
                ? TransactionDirection.inflow
                : TransactionDirection.outflow,
            kind: Value(
              inflow ?? false ? TransactionKind.received : TransactionKind.till,
            ),
            source: TransactionSource.sms,
            dedupeKey: Value('key-$account-${n++}'),
            messageHash: Value('message-$account-$n'),
            balanceAfterMinor: Value(balance),
          );
      // KES 1,000 in, then 100 and 50 paid: the 200 gap is after the
      // second balance, or after the third.
      await transactions.addNew([
        message(kes(1000), kes(1000), inflow: true),
        message(kes(100), gapFirst ? kes(700) : kes(900)),
        message(kes(50), gapFirst ? kes(650) : kes(650)),
      ]);
      final correction = await DriftBalancesRepository(db).addGapCorrection(
        account,
        differenceMinor: -kes(200),
        at: minute,
        currency: 'KES',
      );
      return (account, correction);
    }

    final (_, last) = await setUpMinute(gapFirst: false);
    final (_, middle) = await setUpMinute(gapFirst: true);

    expect(await stateSameMinuteCorrections(db), 1);
    Future<int?> stated(int id) async => (await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(id))).getSingle()).balanceAfterMinor;
    // The gap at the last balance of the minute: the correction states it.
    expect(await stated(last), kes(650));
    // The gap at the second: the correction sorts after the third, so it
    // cannot state the second's balance, and stays as it was.
    expect(await stated(middle), isNull);
  });

  test('a correction recorded a second before a later balance is left as '
      'it is', () async {
    final mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 11, 1, 0),
            institutionId: const Value('mpesa'),
          ),
        );
    await transactions.addNew([
      TransactionsCompanion.insert(
        accountId: mpesa,
        occurredAt: eat(2026, 11, 10, 10, 5),
        amountMinor: kes(1000),
        direction: TransactionDirection.inflow,
        kind: const Value(TransactionKind.received),
        source: TransactionSource.sms,
        dedupeKey: const Value('one'),
        messageHash: const Value('one'),
        balanceAfterMinor: Value(kes(1000)),
      ),
    ]);
    await DriftBalancesRepository(db).addGapCorrection(
      mpesa,
      differenceMinor: -kes(200),
      at: eat(2026, 11, 10, 10, 5),
      currency: 'KES',
    );

    expect(await stateSameMinuteCorrections(db), 0);
  });
}
