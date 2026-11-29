import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/categories_repository.dart';
import 'package:pesaclarity/src/data/repositories/category_suggestions_repository.dart';
import 'package:pesaclarity/src/data/repositories/payees_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/similar_payees.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';

final _at = DateTime.utc(2026, 11, 27, 6);

/// One made-up space's database, with what the tests do in it.
class _Space {
  _Space() : db = AppDatabase(NativeDatabase.memory()) {
    repo = DriftCategorySuggestionsRepository(db);
  }

  final AppDatabase db;
  late final DriftCategorySuggestionsRepository repo;
  int? _account;

  Future<int> category(String key) async => (await (db.select(
    db.categories,
  )..where((c) => c.key.equals(key))).getSingle()).id;

  /// A payment read from a message, to [name] on [till].
  Future<LedgerEntry> paid(
    String name, {
    String? till,
    int? payeeId,
    int? setByHand,
    int? assigned,
    TransactionSource source = TransactionSource.sms,
    int? lentLoanId,
    int? transferAccountId,
    PayeeIdentifierKind kind = PayeeIdentifierKind.till,
  }) async {
    final account = _account ??= await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026, 9),
          ),
        );
    final id = await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: _at,
            amountMinor: 30000,
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.till),
            source: source,
            payeeId: Value(payeeId),
            counterpartyName: Value(name),
            counterpartyKind: Value(till == null ? null : kind),
            counterpartyValue: Value(till),
            categoryOverrideId: Value(setByHand),
            autoCategoryId: Value(assigned),
            autoCategorySource: Value(
              assigned == null ? null : SuggestionSource.model,
            ),
            autoCategoryConfidence: Value(assigned == null ? null : 0.9),
            lentLoanId: Value(lentLoanId),
            transferAccountId: Value(transferAccountId),
          ),
        );
    return LedgerEntry(
      id: id,
      accountId: account,
      occurredAt: _at,
      amountMinor: 30000,
      direction: TransactionDirection.outflow,
      kind: TransactionKind.till,
      payeeId: payeeId,
      counterpartyName: name,
      counterpartyKind: till == null ? null : kind,
      counterpartyValue: till,
    );
  }

  Future<SimilarPayeeIndex> index() => repo.watchSimilarPayees().first;
}

/// Lets the database's stream queries run and deliver.
Future<void> _settle() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Every name, number and till here is made up.
void main() {
  late _Space space;

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    space = _Space();
  });
  tearDown(() => space.db.close());

  test(
    'learns from a category set by hand, never one the app assigned',
    () async {
      final groceries = await space.category('groceries');
      final eatingOut = await space.category('eating_out');
      final byHand = await space.paid('ZAWADI GREENS KILIMANI', till: '000111');
      await space.repo.confirm(byHand, categoryId: groceries, at: _at);
      // The app's own guess, however sure.
      await space.paid('TAMU TAMU HOTEL', till: '000222', assigned: eatingOut);

      final index = await space.index();
      final match = index.nearest('ZAWADI GREENS WESTLANDS')!;
      expect(match.categoryId, groceries);
      expect(match.name, 'ZAWADI GREENS KILIMANI');
      expect(index.nearest('TAMU TAMU HOTEL WESTLANDS'), isNull);
      expect(index.nearest('TAMU TAMU HOTEL'), isNull);
    },
  );

  test('learns from a category the person gave a payee', () async {
    final groceries = await space.category('groceries');
    final payee = await DriftPayeesRepository(space.db).name(
      PayeeIdentifier.till('000111')!,
      displayName: 'Mama Pima',
      defaultCategoryId: groceries,
    );
    // The payee is found by its own name and by what messages print.
    await space.paid('PIMA WANGARI GROCERS', till: '000111', payeeId: payee);

    final index = await space.index();
    expect(index.nearest('MAMA PIMA SHOP')!.categoryId, groceries);
    final printed = index.nearest('PIMA WANGARI GROCERS RUAKA')!;
    expect(printed.categoryId, groceries);
    expect(printed.name, 'Mama Pima');
  });

  test(
    'learns from "Use for all", for a payee with a number or none',
    () async {
      final eatingOut = await space.category('eating_out');
      final groceries = await space.category('groceries');
      final hotel = await space.paid('TAMU TAMU HOTEL', till: '000222');
      await space.repo.confirm(hotel, categoryId: groceries, at: _at);
      // What is used for all stands, whatever one transaction was set to.
      await space.repo.useForPayee(hotel, categoryId: eatingOut, at: _at);
      final line = await space.paid('Bidii Hardware 14');
      await space.repo.useForPayee(line, categoryId: groceries, at: _at);

      final index = await space.index();
      expect(index.nearest('TAMU TAMU HOTEL RUAKA')!.categoryId, eatingOut);
      final byName = index.nearest('BIDII HARDWARE LTD')!;
      expect(byName.categoryId, groceries);
      expect(byName.name, 'BIDII HARDWARE');
    },
  );

  test(
    'a payee set to two categories goes by most, and a tie by none',
    () async {
      final groceries = await space.category('groceries');
      final eatingOut = await space.category('eating_out');
      for (final category in [groceries, eatingOut, groceries]) {
        await space.paid('ZAWADI GREENS', till: '000111', setByHand: category);
      }
      for (final category in [groceries, eatingOut]) {
        await space.paid('PENDO MART', till: '000333', setByHand: category);
      }

      final index = await space.index();
      expect(index.nearest('ZAWADI GREENS RUAKA')!.categoryId, groceries);
      expect(index.nearest('PENDO MART RUAKA'), isNull);
    },
  );

  test('a till and a paybill with the same number are two payees', () async {
    final groceries = await space.category('groceries');
    await space.paid('ZAWADI GREENS', till: '000111', setByHand: groceries);
    await space.paid(
      'ZAWADI GREENS',
      till: '000111',
      kind: PayeeIdentifierKind.paybill,
      setByHand: groceries,
    );

    final index = await space.index();
    // Each is left out for its own payments only.
    for (final own in ['id:till:000111', 'id:paybill:000111']) {
      expect(index.nearest('ZAWADI GREENS', sameAs: [own]), isNotNull);
    }
    expect(
      index.nearest(
        'ZAWADI GREENS',
        sameAs: ['id:till:000111', 'id:paybill:000111'],
      ),
      isNull,
    );
  });

  test('not from money typed in, own transfers or what a loan filed', () async {
    final groceries = await space.category('groceries');
    final other = await space.db
        .into(space.db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'Bank',
            type: AccountType.bank,
            openingDate: DateTime.utc(2026, 9),
          ),
        );
    await space.paid(
      'ZAWADI GREENS',
      setByHand: groceries,
      source: TransactionSource.manual,
    );
    await space.paid(
      'TAMU TAMU HOTEL',
      till: '000222',
      setByHand: groceries,
      transferAccountId: other,
    );
    await space.paid(
      'MFANO MOJA',
      till: '000333',
      setByHand: groceries,
      lentLoanId: 1,
    );

    final index = await space.index();
    expect(index.isEmpty, isTrue);
    expect(index.nearest('ZAWADI GREENS'), isNull);
  });

  test('not from a payee whose money has meant different things', () async {
    final groceries = await space.category('groceries');
    final payee = await space.db
        .into(space.db.payees)
        .insert(
          PayeesCompanion.insert(
            displayName: 'Mfano Moja',
            defaultCategoryId: Value(groceries),
            askPurpose: const Value(true),
          ),
        );
    await space.paid('MFANO MOJA', payeeId: payee, setByHand: groceries);

    expect((await space.index()).nearest('MFANO MOJA 2'), isNull);
  });

  test('a subcategory is learnt as that subcategory', () async {
    final groceries = await space.category('groceries');
    final household = await DriftCategoriesRepository(space.db).create(
      name: 'Household things',
      type: CategoryType.expense,
      parentId: groceries,
    );
    await space.paid(
      'ZAWADI GREENS KILIMANI',
      till: '000111',
      setByHand: household,
    );

    final match = (await space.index()).nearest('ZAWADI GREENS WESTLANDS')!;
    expect(match.categoryId, household);
  });

  test(
    'follows a category set, a payee renamed and a category taken off',
    () async {
      final groceries = await space.category('groceries');
      final indexes = <SimilarPayeeIndex>[];
      final watching = space.repo.watchSimilarPayees().listen(indexes.add);
      addTearDown(watching.cancel);
      await _settle();
      expect(indexes, hasLength(1));
      expect(indexes.last.isEmpty, isTrue);

      // New payments alone change nothing that was sorted: no new index.
      final entry = await space.paid('ZAWADI GREENS KILIMANI', till: '000111');
      await space.paid('TAMU TAMU HOTEL', till: '000222');
      await _settle();
      expect(indexes, hasLength(1));

      await space.repo.confirm(entry, categoryId: groceries, at: _at);
      await _settle();
      expect(indexes, hasLength(2));
      expect(
        indexes.last.nearest('ZAWADI GREENS WESTLANDS')!.name,
        'ZAWADI GREENS KILIMANI',
      );

      final payees = DriftPayeesRepository(space.db);
      final payee = await payees.name(
        PayeeIdentifier.till('000111')!,
        displayName: 'Zawadi',
      );
      await _settle();
      expect(indexes.last.nearest('ZAWADI GREENS WESTLANDS')!.name, 'Zawadi');
      await payees.update(payee, displayName: 'Mama Zawadi Greens');
      await _settle();
      final renamed = indexes.last.nearest('ZAWADI GREENS WESTLANDS')!;
      expect(renamed.name, 'Mama Zawadi Greens');
      expect(renamed.categoryId, groceries);

      await DriftCategoriesRepository(space.db).setOverride(entry.id, null);
      await _settle();
      expect(indexes.last.nearest('ZAWADI GREENS WESTLANDS'), isNull);
    },
  );

  test('a payee sorted in one space sorts nothing in another', () async {
    final business = _Space();
    addTearDown(business.db.close);
    final groceries = await space.category('groceries');
    await space.paid(
      'ZAWADI GREENS KILIMANI',
      till: '000111',
      setByHand: groceries,
    );
    // The other space has the same payee, not sorted there.
    await business.paid('ZAWADI GREENS KILIMANI', till: '000111');

    expect((await space.index()).nearest('ZAWADI GREENS WESTLANDS'), isNotNull);
    final other = await business.index();
    expect(other.isEmpty, isTrue);
    expect(other.nearest('ZAWADI GREENS WESTLANDS'), isNull);
  });

  test('a word many of the payees carry weighs less', () async {
    final groceries = await space.category('groceries');
    await space.paid('JOHN KAMAU', till: '000111', setByHand: groceries);
    for (final (i, name) in [
      'JOHN MWANGI',
      'JOHN OTIENO',
      'JOHN NJOROGE',
    ].indexed) {
      await space.paid(name, till: '00020$i');
    }

    final index = await space.index();
    // Counted over every payee, sorted or not.
    expect(index.weight('JOHN'), closeTo(0.48, 0.01));
    expect(index.weight('KAMAU'), 1);
    expect(index.nearest('JOHN MWANGI'), isNull);
    expect(index.nearest('JOHN KAMAU 2')!.categoryId, groceries);
  });

  test('knows the numbers each sorted payee is on', () async {
    final rent = await space.category('rent');
    const one = PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001');
    const two = PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***002');
    const three = PayeeIdentifier.stored(
      PayeeIdentifierKind.phone,
      '0700***003',
    );
    await space.paid(
      'JOHN KAMAU',
      till: one.value,
      kind: PayeeIdentifierKind.phone,
      setByHand: rent,
    );
    final payees = DriftPayeesRepository(space.db);
    final mary = await payees.name(
      two,
      displayName: 'Mary Atieno',
      defaultCategoryId: rent,
    );
    // Known by a name alone: no number.
    await space.paid('MFANO MOJA', setByHand: rent);

    final indexes = <SimilarPayeeIndex>[];
    final watching = space.repo.watchSimilarPayees().listen(indexes.add);
    addTearDown(watching.cancel);
    await _settle();
    expect(indexes.last.numbersOf('id:phone:0700***001'), [one]);
    expect(indexes.last.nearest('JOHN KAMAU')!.numbers, [one]);
    expect(indexes.last.numbersOf('payee:$mary'), [two]);
    expect(indexes.last.nearest('MFANO MOJA')!.numbers, isEmpty);

    // A number given to a payee follows.
    await payees.addIdentifier(mary, three);
    await _settle();
    expect(indexes.last.numbersOf('payee:$mary'), [two, three]);
  });
}
