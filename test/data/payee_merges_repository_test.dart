import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/category_suggestions_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/payee_merges_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/books/book_account.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';
import 'package:pesaclarity/src/domain/payees/payee_merge.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

/// Every name and number here is made up.
const _sorted = '0700***001';
const _named = '0700***002';
const _third = '0700***003';

PayeeIdentifier _phone(String value) =>
    PayeeIdentifier.stored(PayeeIdentifierKind.phone, value);

/// One person's records: JOHN KAMAU on [_sorted], not named, sorted as
/// rent with "Use for all"; and John Kamau, named, on [_named], not sorted.
class _Book {
  _Book(this.db) : repo = PayeeMergesRepository(db);

  final AppDatabase db;
  final PayeeMergesRepository repo;
  late int account;
  late int rent;
  late int groceries;
  late int john;

  Future<int> category(String key) async => (await (db.select(
    db.categories,
  )..where((c) => c.key.equals(key))).getSingle()).id;

  Future<void> seed() async {
    account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026, 9),
            openingBalanceMinor: Value(kes(20000)),
          ),
        );
    rent = await category('rent');
    groceries = await category('groceries');
    john = await payee('John Kamau', _named);
    await sent(_named, eat(2026, 11, 28, 10));
    await sent(_named, eat(2026, 11, 18), amount: 500);
    await sent(_named, eat(2026, 11, 17), amount: 300, inflow: true);
    await sent(_sorted, eat(2026, 11, 27, 18), setByHand: rent);
    for (final day in [20, 13, 6, 2]) {
      await sent(_sorted, eat(2026, 11, day, 18), used: rent);
    }
    for (final key in ['id:phone:$_sorted', 'name:john kamau']) {
      await db
          .into(db.categoryCorrections)
          .insert(
            CategoryCorrectionsCompanion.insert(
              payeeKey: key,
              categoryId: rent,
              updatedAt: eat(2026, 11, 27, 19),
            ),
          );
    }
  }

  Future<int> payee(
    String name,
    String number, {
    int? category,
    LeakType leakType = LeakType.none,
    bool askPurpose = false,
  }) async {
    final id = await db
        .into(db.payees)
        .insert(
          PayeesCompanion.insert(
            displayName: name,
            defaultCategoryId: Value(category),
            leakType: Value(leakType),
            askPurpose: Value(askPurpose),
          ),
        );
    await db
        .into(db.payeeIdentifiers)
        .insert(
          PayeeIdentifiersCompanion.insert(
            payeeId: id,
            kind: PayeeIdentifierKind.phone,
            value: number,
          ),
        );
    return id;
  }

  /// Money sent to [number], or from it when [inflow], as a message read
  /// it: linked to the payee the number has.
  Future<int> sent(
    String number,
    DateTime at, {
    int amount = 1500,
    bool inflow = false,
    int? setByHand,
    int? used,
  }) async {
    final payee = (await (db.select(
      db.payeeIdentifiers,
    )..where((r) => r.value.equals(number))).getSingleOrNull())?.payeeId;
    return db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: at,
            amountMinor: kes(amount),
            direction: inflow
                ? TransactionDirection.inflow
                : TransactionDirection.outflow,
            kind: Value(
              inflow ? TransactionKind.received : TransactionKind.sent,
            ),
            feeMinor: Value(inflow ? 0 : kes(15)),
            source: TransactionSource.sms,
            payeeId: Value(payee),
            counterpartyName: const Value('JOHN KAMAU'),
            counterpartyKind: const Value(PayeeIdentifierKind.phone),
            counterpartyValue: Value(number),
            categoryOverrideId: Value(setByHand),
            autoCategoryId: Value(used),
            autoCategorySource: Value(
              used == null ? null : SuggestionSource.correction,
            ),
            autoCategoryConfidence: Value(used == null ? null : 1.0),
          ),
        );
  }

  /// What each payee has: the payees, their numbers, every transaction as
  /// stored, the person's category choices, debts, subscriptions, tags and
  /// money lent.
  Future<Map<String, Object>> everything() async => {
    'payees': await (db.select(
      db.payees,
    )..orderBy([(p) => OrderingTerm.asc(p.id)])).get(),
    'numbers': {
      for (final r in await db.select(db.payeeIdentifiers).get())
        (r.payeeId, r.kind, r.value),
    },
    'transactions': await (db.select(
      db.transactions,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get(),
    'corrections': await db.select(db.categoryCorrections).get(),
    'debts': await db.select(db.debts).get(),
    'subscriptions': await db.select(db.subscriptions).get(),
    'tags': await db.select(db.transactionTags).get(),
    'lent': await db.select(db.lentLoans).get(),
  };

  /// Each transaction's money: what a merge must never change.
  Future<List<Object>> money() async => [
    for (final t in await (db.select(
      db.transactions,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get())
      (
        t.id,
        t.accountId,
        t.occurredAt,
        t.amountMinor,
        t.direction,
        t.kind,
        t.feeMinor,
        t.currency,
      ),
  ];

  Future<Map<int, int?>> shown(String number) =>
      shownCategories(db, db.transactions.counterpartyValue.equals(number));

  Future<PayeeMergePlan> plan() async => planMerge(
    (await repo.partyOfPayee(john))!,
    await repo.partyOfNumber(_phone(_sorted)),
  )!;
}

void main() {
  late _Book book;

  setUp(() async {
    book = _Book(openTestDatabase());
    await book.seed();
  });

  test('says who each side is, as "Same person?" lists them', () async {
    final john = (await book.repo.partyOfPayee(book.john))!;
    expect(john.name, 'John Kamau');
    expect(john.numbers, [_phone(_named)]);
    expect(john.transactionCount, 3);
    expect(john.categoryName, isNull);

    final sorted = await book.repo.partyOfNumber(_phone(_sorted));
    expect(sorted.isNamed, isFalse);
    expect(sorted.name, 'JOHN KAMAU');
    expect(sorted.transactionCount, 5);
    expect(sorted.categoryName, 'Rent and housing');

    final plan = planMerge(john, sorted)!;
    expect(plan.kept.payeeId, book.john);
    expect(plan.name, 'John Kamau');
    expect(plan.categoryName, 'Rent and housing');
  });

  test('a merge makes one payee of both numbers, and a split puts back '
      'exactly what each had', () async {
    final before = await book.everything();
    final merged = await book.repo.merge(
      await book.plan(),
      at: eat(2026, 11, 28),
    );
    expect(merged.payeeName, 'John Kamau');
    expect(merged.numberCount, 2);

    final transactions = await book.db.select(book.db.transactions).get();
    expect(transactions.map((t) => t.payeeId).toSet(), {book.john});
    final john = (await book.repo.partyOfPayee(book.john))!;
    expect(john.categoryId, book.rent);
    expect(john.transactionCount, 8);
    // Their transactions take its category, unless one was set by hand.
    expect((await book.shown(_named)).values.toSet(), {book.rent});
    final numbers = (await book.repo.numbersOf(book.john))!.numbers;
    expect(numbers.map((n) => (n.number.value, n.transactionCount)), [
      (_named, 3),
      (_sorted, 5),
    ]);
    expect(numbers.first.mergeId, isNull);
    expect(numbers.last.mergeId, merged.mergeId);
    expect((await book.repo.partyOfNumber(_phone(_sorted))).payeeId, book.john);

    final split = (await book.repo.splitOf(merged.mergeId))!;
    expect(split.numbers, [_phone(_sorted)]);
    expect(split.transactionCount, 5);
    expect(split.formerName, 'JOHN KAMAU');
    expect(split.formerWasPayee, isFalse);
    expect(split.categoryName, 'Rent and housing');
    expect(split.formerCategoryName, 'Rent and housing');

    await book.repo.split(merged.mergeId);
    expect(await book.everything(), before);
    expect(await book.repo.splitOf(merged.mergeId), isNull);
    // Split twice changes nothing.
    await book.repo.split(merged.mergeId);
    expect(await book.everything(), before);
  });

  test('a payee that joins another comes back as it was, with its '
      'transactions, debts, subscription, tags and loans', () async {
    final db = book.db;
    final other = await book.payee(
      'JOHN KAMAU',
      _third,
      category: book.groceries,
      leakType: LeakType.friends,
      askPurpose: true,
    );
    final lent = await db
        .into(db.lentLoans)
        .insert(
          LentLoansCompanion.insert(
            person: 'JOHN KAMAU',
            amountMinor: kes(700),
            lentOn: eat(2026, 11, 10),
          ),
        );
    final paid = await book.sent(_third, eat(2026, 11, 10, 9), amount: 700);
    await (db.update(db.transactions)..where((t) => t.id.equals(paid))).write(
      TransactionsCompanion(lentLoanId: Value(lent)),
    );
    final typed = await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: book.account,
            occurredAt: eat(2026, 11, 11, 9),
            amountMinor: kes(200),
            direction: TransactionDirection.outflow,
            source: TransactionSource.manual,
            payeeId: Value(other),
          ),
        );
    final tag = await db
        .into(db.tags)
        .insert(TagsCompanion.insert(name: 'Shamba'));
    await db
        .into(db.transactionTags)
        .insert(
          TransactionTagsCompanion.insert(transactionId: paid, tagId: tag),
        );
    final debt = await db
        .into(db.debts)
        .insert(
          DebtsCompanion.insert(
            lender: 'JOHN KAMAU',
            type: DebtType.family,
            startingBalanceMinor: kes(1000),
            isFormal: const Value(false),
            payeeId: Value(other),
          ),
        );
    final subscription = await db
        .into(db.subscriptions)
        .insert(
          SubscriptionsCompanion.insert(
            name: 'JOHN KAMAU',
            payeeId: Value(other),
            amountMinor: kes(700),
            frequency: RecurrenceFrequency.monthly,
            nextDate: eat(2026, 12, 10),
            status: SubscriptionStatus.tracking,
          ),
        );
    await db
        .into(db.categoryCorrections)
        .insert(
          CategoryCorrectionsCompanion.insert(
            payeeKey: 'payee:$other',
            categoryId: book.groceries,
            updatedAt: eat(2026, 11, 12),
          ),
        );
    final before = await book.everything();

    final plan = planMerge(
      (await book.repo.partyOfPayee(book.john))!,
      (await book.repo.partyOfPayee(other))!,
    )!;
    expect(plan.kept.payeeId, book.john);
    final merged = await book.repo.merge(plan, at: eat(2026, 11, 28));
    expect(await book.repo.partyOfPayee(other), isNull);
    expect(
      (await (db.select(
        db.transactions,
      )..where((t) => t.id.isIn([paid, typed]))).get()).map((t) => t.payeeId),
      [book.john, book.john],
    );
    expect((await db.select(db.debts).getSingle()).payeeId, book.john);
    expect((await db.select(db.subscriptions).getSingle()).payeeId, book.john);
    expect(
      (await (db.select(
        db.payees,
      )..where((p) => p.id.equals(book.john))).getSingle()).defaultCategoryId,
      book.groceries,
    );

    final split = (await book.repo.splitOf(merged.mergeId))!;
    expect(split.formerWasPayee, isTrue);
    expect(split.formerName, 'JOHN KAMAU');
    expect(split.transactionCount, 2);

    await book.repo.split(merged.mergeId);
    expect(await book.everything(), before);
    expect((await db.select(db.debts).getSingle()).id, debt);
    expect((await db.select(db.subscriptions).getSingle()).id, subscription);
  });

  test('new messages from either number land on the merged payee, and on '
      'their own payee again once split', () async {
    final merged = await book.repo.merge(
      await book.plan(),
      at: eat(2026, 11, 28),
    );
    final transactions = DriftTransactionsRepository(book.db);
    TransactionsCompanion message(String number, int minute) =>
        TransactionsCompanion.insert(
          accountId: book.account,
          occurredAt: eat(2026, 11, 29, 9, minute),
          amountMinor: kes(250),
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.sent),
          source: TransactionSource.sms,
          counterpartyName: const Value('JOHN KAMAU'),
          counterpartyKind: const Value(PayeeIdentifierKind.phone),
          counterpartyValue: Value(number),
        );
    final fromSorted = await transactions.add(message(_sorted, 1));
    final fromNamed = await transactions.add(message(_named, 2));
    // The same number printed in full, by a bank.
    final inFull = await transactions.add(message('0700000001', 3));
    Future<int?> payeeOf(int id) async => (await (book.db.select(
      book.db.transactions,
    )..where((t) => t.id.equals(id))).getSingle()).payeeId;
    for (final id in [fromSorted, fromNamed, inFull]) {
      expect(await payeeOf(id), book.john);
    }
    expect((await book.shown(_sorted))[fromSorted], book.rent);

    await book.repo.split(merged.mergeId);
    expect(await payeeOf(fromSorted), isNull);
    expect(await payeeOf(inFull), isNull);
    expect(await payeeOf(fromNamed), book.john);
  });

  test('the books are unchanged by a merge and by a split', () async {
    final journal = JournalRepository(book.db, clock: () => eat(2026, 12, 1));
    Future<Map<(BookAccount, String), int>> books() async {
      await journal.sync();
      expect(await journal.unbalanced(), isEmpty);
      return journal.balances();
    }

    Map<(BookAccount, String), int> held(Map<(BookAccount, String), int> b) => {
      for (final MapEntry(:key, :value) in b.entries)
        if (key.$1.accountClass != BookAccountClass.income &&
            key.$1.accountClass != BookAccountClass.expense)
          key: value,
    };
    int net(Map<(BookAccount, String), int> b) => b.entries.fold(
      0,
      (sum, e) => switch (e.key.$1.accountClass) {
        BookAccountClass.income => sum + e.value,
        BookAccountClass.expense => sum - e.value,
        _ => sum,
      },
    );

    final before = await books();
    final money = await book.money();
    final merged = await book.repo.merge(
      await book.plan(),
      at: eat(2026, 11, 28),
    );
    final whileMerged = await books();
    // What every account holds and owes stays; only which category the
    // payee's uncategorised money is under moves, as the sheet says.
    expect(held(whileMerged), held(before));
    expect(net(whileMerged), net(before));
    expect(await book.money(), money);

    await book.repo.split(merged.mergeId);
    expect(await books(), before);
    expect(await book.money(), money);
  });

  test('"Someone else" is remembered for that pair, either way round, and '
      'they are not offered again', () async {
    final john = (await book.repo.partyOfPayee(book.john))!;
    final sorted = await book.repo.partyOfNumber(_phone(_sorted));
    expect((await book.repo.namesakesOf(book.john)).map((p) => p.name), [
      'JOHN KAMAU',
    ]);
    expect(await book.repo.areApart(john, sorted), isFalse);

    await book.repo.markApart(sorted, john, at: eat(2026, 11, 28));
    expect(await book.repo.areApart(john, sorted), isTrue);
    expect(await book.repo.areApart(sorted, john), isTrue);
    expect(await book.repo.namesakesOf(book.john), isEmpty);
    // Saying it again changes nothing.
    await book.repo.markApart(john, sorted, at: eat(2026, 11, 29));
    expect(await book.db.select(book.db.payeesApart).get(), hasLength(1));
  });

  test('the nearest-match index follows a merge and a split', () async {
    final suggestions = DriftCategorySuggestionsRepository(book.db);
    String numbers(List<PayeeIdentifier> of) =>
        of.map((n) => n.value).join(', ');
    // The sorted payee [_sorted] is, John Kamau's numbers as a sorted
    // payee, and the sorted payee a new JOHN KAMAU is most like.
    Future<List<Object?>> index() async {
      final index = await suggestions.watchSimilarPayees().first;
      final like = index.nearest('JOHN KAMAU');
      return [
        numbers(index.numbersOf('id:phone:$_sorted')),
        numbers(index.numbersOf('payee:${book.john}')),
        like?.name,
        like?.categoryId,
        if (like != null) numbers(like.numbers),
      ];
    }

    final before = await index();
    expect(before, [_sorted, '', 'JOHN KAMAU', book.rent, _sorted]);

    final merged = await book.repo.merge(
      await book.plan(),
      at: eat(2026, 11, 28),
    );
    // One sorted payee, John Kamau, known by both numbers.
    expect(await index(), [
      '',
      '$_sorted, $_named',
      'John Kamau',
      book.rent,
      '$_sorted, $_named',
    ]);

    await book.repo.split(merged.mergeId);
    expect(await index(), before);
  });

  test('two numbers no payee names, two payees that each took in another, '
      'and the same payee twice are never offered', () async {
    final sorted = await book.repo.partyOfNumber(_phone(_sorted));
    final third = await book.repo.partyOfNumber(_phone(_third));
    expect(planMerge(sorted, third), isNull);
    final john = (await book.repo.partyOfPayee(book.john))!;
    expect(planMerge(john, john), isNull);
    expect(
      planMerge(
        PayeeParty(
          payeeId: 1,
          name: 'John Kamau',
          numbers: [_phone(_named)],
          hasMerged: true,
        ),
        PayeeParty(
          payeeId: 2,
          name: 'John Kamau',
          numbers: [_phone(_third)],
          hasMerged: true,
        ),
      ),
      isNull,
    );
  });
}
