import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/category_suggestions_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/suggester.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/features/categoriser/application/auto_categoriser.dart';

/// A model that, like rayo's, cannot run once closed, and is closed by
/// [onScore] partway through a run, as a reload after on-phone learning
/// would.
class _ReloadedModel implements Categoriser {
  _ReloadedModel(this.onScore);

  final void Function(int scored) onScore;
  var scored = 0;
  var closed = false;

  @override
  SuggestionSource get source => SuggestionSource.model;

  @override
  List<CategoryScore> score(CategoriserInput input) {
    if (closed) throw StateError('closed');
    onScore(++scored);
    return const [CategoryScore('groceries', 0.95)];
  }

  @override
  void close() => closed = true;
}

void main() {
  late AppDatabase db;
  late AutoCategoriser autoCategoriser;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    autoCategoriser = AutoCategoriser(db);

    // Seed an account
    await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            id: const Value(1),
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime(2026),
          ),
        );
  });

  tearDown(() => db.close());

  test(
    'auto-categorise writes confident predictions to transactions in local db',
    () async {
      final categories = await db.select(db.categories).get();
      final airtimeCat = categories.firstWhere((c) => c.key == 'airtime_data');

      // Airtime transaction (RuleCategoriser gives 0.9 confidence for airtime kind)
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              id: const Value(101),
              accountId: 1,
              occurredAt: DateTime(2026, 10, 15, 12),
              amountMinor: 10000,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.airtime),
              counterpartyName: const Value('SAFARICOM AIRTIME'),
              source: TransactionSource.sms,
            ),
          );

      final suggester = CategorySuggester(
        categoriser: const RuleCategoriser(),
        categories: [
          for (final c in categories)
            CategoryOption(id: c.id, type: c.type, key: c.key),
        ],
        corrections: const {},
      );

      final changed = await autoCategoriser.autoCategorise(suggester);
      expect(changed, 1);

      final tx = await (db.select(
        db.transactions,
      )..where((t) => t.id.equals(101))).getSingle();
      expect(tx.autoCategoryId, airtimeCat.id);
      expect(tx.autoCategorySource, SuggestionSource.rules);
      expect(tx.autoCategoryConfidence, greaterThanOrEqualTo(0.6));
    },
  );

  test('a model reloaded mid-run stays open until the run ends', () async {
    for (var i = 0; i < 5; i++) {
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: 1,
              occurredAt: DateTime(2026, 10, 15, 12, i),
              amountMinor: 50000,
              direction: TransactionDirection.outflow,
              counterpartyName: Value('DUKA LA MAMA $i'),
              source: TransactionSource.sms,
            ),
          );
    }
    final categories = await db.select(db.categories).get();
    late SharedCategoriser loaded;
    final model = _ReloadedModel((scored) {
      // The provider disposes the model it loaded, between two rows.
      if (scored == 2) loaded.close();
    });
    loaded = SharedCategoriser(model);
    final suggester = CategorySuggester(
      categoriser: loaded,
      categories: [
        for (final c in categories)
          CategoryOption(id: c.id, type: c.type, key: c.key),
      ],
      corrections: const {},
    );

    final changed = await autoCategoriser.autoCategorise(suggester);

    expect(changed, 5, reason: 'every row was categorised');
    expect(model.closed, isTrue, reason: 'closed once the run ended');
    // A run that starts after the reload leaves it to the new model.
    expect(await autoCategoriser.autoCategorise(suggester), 0);
    expect(model.scored, 5);
  });

  test(
    'auto-categorise respects manual overrides and payee defaults',
    () async {
      // Transaction with manual override
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              id: const Value(102),
              accountId: 1,
              occurredAt: DateTime(2026, 10, 15, 12),
              amountMinor: 10000,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.airtime),
              categoryOverrideId: const Value(10),
              source: TransactionSource.sms,
            ),
          );

      final categories = await db.select(db.categories).get();
      final suggester = CategorySuggester(
        categoriser: const RuleCategoriser(),
        categories: [
          for (final c in categories)
            CategoryOption(id: c.id, type: c.type, key: c.key),
        ],
        corrections: const {},
      );

      final changed = await autoCategoriser.autoCategorise(suggester);
      expect(changed, 0);

      final tx = await (db.select(
        db.transactions,
      )..where((t) => t.id.equals(102))).getSingle();
      expect(tx.autoCategoryId, isNull);
      expect(tx.categoryOverrideId, 10);
    },
  );
  group('a payee like one sorted by hand', () {
    late DriftCategorySuggestionsRepository choices;
    late int groceries;
    late int eatingOut;

    setUp(() async {
      choices = DriftCategorySuggestionsRepository(db);
      Future<int> category(String key) async => (await (db.select(
        db.categories,
      )..where((c) => c.key.equals(key))).getSingle()).id;
      groceries = await category('groceries');
      eatingOut = await category('eating_out');
    });

    /// A made-up till payment read from a message.
    Future<LedgerEntry> paid(String name, String till, {int? setByHand}) async {
      final at = DateTime.utc(2026, 11, 27, 9);
      final id = await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: 1,
              occurredAt: at,
              amountMinor: 50000,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.till),
              counterpartyName: Value(name),
              counterpartyKind: const Value(PayeeIdentifierKind.till),
              counterpartyValue: Value(till),
              categoryOverrideId: Value(setByHand),
              source: TransactionSource.sms,
            ),
          );
      return LedgerEntry(
        id: id,
        accountId: 1,
        occurredAt: at,
        amountMinor: 50000,
        direction: TransactionDirection.outflow,
        kind: TransactionKind.till,
        counterpartyName: name,
        counterpartyKind: PayeeIdentifierKind.till,
        counterpartyValue: till,
      );
    }

    Future<TransactionRecord> read(LedgerEntry entry) => (db.select(
      db.transactions,
    )..where((t) => t.id.equals(entry.id))).getSingle();

    /// The suggester as the app builds it now: the rules, the person's
    /// choices, and the payees they have sorted.
    Future<CategorySuggester> suggester() async => CategorySuggester(
      categoriser: const RuleCategoriser(),
      categories: [
        for (final c in await db.select(db.categories).get())
          CategoryOption(id: c.id, type: c.type, key: c.key),
      ],
      corrections: await choices.watchCorrections().first,
      similarPayees: await choices.watchSimilarPayees().first,
    );

    test('sorts new payments, and leaves the ones already there', () async {
      final sorted = await paid('ZAWADI GREENS KILIMANI', '000111');
      final earlier = await paid('ZAWADI GREENS WESTLANDS', '000222');
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);

      // The person sorts one payee by hand.
      await choices.confirm(
        sorted,
        categoryId: groceries,
        at: DateTime.utc(2026, 11, 27, 10),
      );
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      expect((await read(earlier)).autoCategoryId, isNull);
      // It is offered there, for the person to accept.
      final offered = (await suggester()).suggest(earlier)!;
      expect(offered.categoryId, groceries);
      expect(offered.like, 'ZAWADI GREENS KILIMANI');

      // A first payment to another branch comes out the same...
      final branch = await paid('ZAWADI GREENS RUAKA', '000333');
      // ...one only somewhat alike is left to be confirmed...
      final somewhat = await paid('ZAWADI GREENS SPARES KILIMANI', '000444');
      // ...and one that shares a word is not touched.
      final unlike = await paid('ZAWADI FUNDIS', '000555');
      expect(await autoCategoriser.autoCategorise(await suggester()), 1);

      final stored = await read(branch);
      expect(stored.autoCategoryId, groceries);
      expect(stored.autoCategorySource, SuggestionSource.similarPayee);
      expect(stored.autoCategoryConfidence, 0.9);
      expect(stored.categoryOverrideId, isNull);
      expect((await read(somewhat)).autoCategoryId, isNull);
      final toConfirm = (await suggester()).suggest(somewhat)!;
      expect(toConfirm.categoryId, groceries);
      expect(autoApplies(toConfirm), isFalse);
      expect((await read(unlike)).autoCategoryId, isNull);
      expect((await suggester()).suggest(unlike), isNull);
      expect((await read(earlier)).autoCategoryId, isNull);
      expect((await read(sorted)).categoryOverrideId, groceries);

      // Nothing more to do on the next run.
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
    });

    test('a person of the same name on another number is asked', () async {
      /// A made-up payment sent to [name] on [phone].
      Future<LedgerEntry> sent(String name, String phone) async {
        final at = DateTime.utc(2026, 11, 27, 9);
        final id = await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: 1,
                occurredAt: at,
                amountMinor: 50000,
                direction: TransactionDirection.outflow,
                kind: const Value(TransactionKind.sent),
                counterpartyName: Value(name),
                counterpartyKind: const Value(PayeeIdentifierKind.phone),
                counterpartyValue: Value(phone),
                source: TransactionSource.sms,
              ),
            );
        return LedgerEntry(
          id: id,
          accountId: 1,
          occurredAt: at,
          amountMinor: 50000,
          direction: TransactionDirection.outflow,
          kind: TransactionKind.sent,
          counterpartyName: name,
          counterpartyKind: PayeeIdentifierKind.phone,
          counterpartyValue: phone,
        );
      }

      final first = await sent('JOHN KAMAU', '0700***001');
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      // Sorted by hand and used for all of that number and that name.
      await choices.confirm(
        first,
        categoryId: eatingOut,
        at: DateTime.utc(2026, 11, 27, 10),
      );
      await choices.useForPayee(
        first,
        categoryId: eatingOut,
        at: DateTime.utc(2026, 11, 27, 10),
      );

      final again = await sent('JOHN KAMAU', '0700***001');
      final other = await sent('JOHN KAMAU', '0700***002');
      await autoCategoriser.autoCategorise(await suggester());
      expect((await read(again)).autoCategoryId, eatingOut);
      // Another number: offered, not applied.
      expect((await read(other)).autoCategoryId, isNull);
      final asked = (await suggester()).suggest(other)!;
      expect(asked.categoryId, eatingOut);
      expect(asked.otherNumber, isTrue);
      expect(asked.likeNumber?.shortLabel, '0700 ••• 001');

      // One an earlier version sorted by the name alone is asked about too.
      final earlier = await sent('JOHN KAMAU', '0700***004');
      await (db.update(
        db.transactions,
      )..where((t) => t.id.equals(earlier.id))).write(
        TransactionsCompanion(
          autoCategoryId: Value(eatingOut),
          autoCategorySource: const Value(SuggestionSource.correction),
          autoCategoryConfidence: const Value(1.0),
        ),
      );
      await autoCategoriser.autoCategorise(await suggester());
      expect((await read(earlier)).autoCategoryId, isNull);
      expect((await suggester()).suggest(earlier)!.otherNumber, isTrue);

      // Once the person says so for that number, it is theirs.
      await choices.useForPayee(
        other,
        categoryId: groceries,
        at: DateTime.utc(2026, 11, 27, 11),
      );
      await autoCategoriser.autoCategorise(await suggester());
      expect((await read(other)).autoCategoryId, groceries);
      expect((await read(again)).autoCategoryId, eatingOut);
    });

    test('never replaces a category set by hand', () async {
      await paid('ZAWADI GREENS KILIMANI', '000111', setByHand: groceries);
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      final own = await paid(
        'ZAWADI GREENS WESTLANDS',
        '000222',
        setByHand: eatingOut,
      );

      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      final stored = await read(own);
      expect(stored.categoryOverrideId, eatingOut);
      expect(stored.autoCategoryId, isNull);
    });

    test('what it gave stays until the person chooses for the payee', () async {
      final sorted = await paid(
        'ZAWADI GREENS KILIMANI',
        '000111',
        setByHand: groceries,
      );
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      final branch = await paid('ZAWADI GREENS RUAKA', '000333');
      expect(await autoCategoriser.autoCategorise(await suggester()), 1);
      expect((await read(branch)).autoCategoryId, groceries);

      // Sorting the first payee differently re-sorts nothing in the ledger.
      await choices.confirm(
        sorted,
        categoryId: eatingOut,
        at: DateTime.utc(2026, 11, 28, 10),
      );
      expect(await autoCategoriser.autoCategorise(await suggester()), 0);
      expect((await read(branch)).autoCategoryId, groceries);

      // Their own choice for the branch does.
      await choices.useForPayee(
        branch,
        categoryId: eatingOut,
        at: DateTime.utc(2026, 11, 28, 11),
      );
      await autoCategoriser.autoCategorise(await suggester());
      final stored = await read(branch);
      expect(stored.autoCategoryId, eatingOut);
      expect(stored.autoCategorySource, SuggestionSource.correction);
    });
  });
}
