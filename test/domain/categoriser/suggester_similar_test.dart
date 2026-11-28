import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/categoriser/categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/similar_payees.dart';
import 'package:pesaclarity/src/domain/categoriser/suggester.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';

/// A model that always gives the same scores.
class _Model implements Categoriser {
  const _Model(this.scores);

  final List<CategoryScore> scores;

  @override
  SuggestionSource get source => SuggestionSource.model;

  @override
  List<CategoryScore> score(CategoriserInput input) => scores;

  @override
  void close() {}
}

LedgerEntry _entry(
  String name, {
  bool inflow = false,
  TransactionKind kind = TransactionKind.till,
  int? payeeId,
  String? till,
}) => LedgerEntry(
  id: 1,
  accountId: 1,
  occurredAt: DateTime.utc(2026, 11, 27, 9),
  amountMinor: 144000,
  direction: inflow
      ? TransactionDirection.inflow
      : TransactionDirection.outflow,
  kind: kind,
  payeeId: payeeId,
  counterpartyName: name,
  counterpartyKind: till == null ? null : PayeeIdentifierKind.till,
  counterpartyValue: till,
);

const _groceries = 1;
const _eatingOut = 2;
const _salary = 3;
const _airtime = 5;
const _household = 11;
const _ownTransfer = 20;
const _moneyLent = 21;

const _categories = [
  CategoryOption(id: _groceries, key: 'groceries', type: CategoryType.expense),
  CategoryOption(id: _eatingOut, key: 'eating_out', type: CategoryType.expense),
  CategoryOption(id: _salary, key: 'salary', type: CategoryType.income),
  CategoryOption(id: _airtime, key: 'airtime_data', type: CategoryType.expense),
  // A subcategory the person made under Groceries.
  CategoryOption(id: _household, type: CategoryType.expense),
  CategoryOption(
    id: _ownTransfer,
    key: 'own_transfer',
    type: CategoryType.transfer,
  ),
  CategoryOption(id: _moneyLent, key: 'money_lent', type: CategoryType.debt),
];

/// A suggester that knows [sorted]: the rules, then [model] (one with no
/// view unless given), as the app runs them, or [categoriser] alone.
CategorySuggester _suggester(
  List<SortedPayee> sorted, {
  Categoriser model = const _Model([]),
  Categoriser? categoriser,
  Map<String, int> corrections = const {},
}) => CategorySuggester(
  categoriser:
      categoriser ??
      RulesFirstCategoriser(rules: const RuleCategoriser(), model: model),
  categories: _categories,
  corrections: corrections,
  similarPayees: SimilarPayeeIndex(sorted),
);

/// Every name here is made up.
void main() {
  const zawadi = SortedPayee(
    key: 'id:till:000111',
    name: 'ZAWADI GREENS KILIMANI',
    categoryId: _household,
  );

  test('a new branch is sorted like the branch sorted by hand', () {
    final s = _suggester([zawadi]);
    final suggestion = s.suggest(
      _entry('ZAWADI GREENS WESTLANDS', till: '000222'),
    )!;
    expect(suggestion.categoryId, _household, reason: 'the subcategory');
    expect(suggestion.source, SuggestionSource.similarPayee);
    expect(suggestion.like, 'ZAWADI GREENS KILIMANI');
    expect(suggestion.percent, 90);
    expect(autoApplies(suggestion), isTrue);
  });

  test('a weaker match is a suggestion to confirm, a weak one nothing', () {
    final s = _suggester([zawadi]);
    final weaker = s.suggest(_entry('ZAWADI GREENS GROCERS KILIMANI'))!;
    expect(weaker.source, SuggestionSource.similarPayee);
    expect(weaker.percent, 67);
    expect(autoApplies(weaker), isFalse);

    expect(s.suggest(_entry('ZAWADI HARDWARE KILIMANI')), isNull);
    expect(s.suggest(_entry('MFANO MOJA')), isNull);
  });

  test('where it applies automatically is its own bar', () {
    CategorySuggestion at(double confidence, SuggestionSource source) =>
        CategorySuggestion(
          categoryId: 1,
          confidence: confidence,
          source: source,
        );
    expect(autoApplies(at(0.85, SuggestionSource.similarPayee)), isTrue);
    expect(autoApplies(at(0.84, SuggestionSource.similarPayee)), isFalse);
    // The model's and the rules' bar is unchanged.
    expect(autoApplies(at(0.6, SuggestionSource.model)), isTrue);
    expect(autoApplies(at(0.59, SuggestionSource.rules)), isFalse);
    expect(autoApplies(at(0.1, SuggestionSource.correction)), isTrue);
  });

  test("the person's own choice for the payee comes first", () {
    final s = _suggester([zawadi], corrections: {'id:till:000222': _eatingOut});
    final suggestion = s.suggest(
      _entry('ZAWADI GREENS WESTLANDS', till: '000222'),
    )!;
    expect(suggestion.categoryId, _eatingOut);
    expect(suggestion.source, SuggestionSource.correction);
    expect(suggestion.like, isNull);
  });

  test('what the rules are certain of stays', () {
    final s = _suggester([
      const SortedPayee(
        key: 'id:till:000111',
        name: 'NAIVAS KILIMANI',
        categoryId: _household,
      ),
      const SortedPayee(
        key: 'id:till:000333',
        name: 'ZAWADI AIRTIME',
        categoryId: _household,
      ),
    ]);
    // A well-known payee, and a message type that settles it.
    final known = s.suggest(_entry('NAIVAS WESTLANDS'))!;
    expect(known.categoryId, _groceries);
    expect(known.source, SuggestionSource.rules);
    final airtime = s.suggest(
      _entry('ZAWADI AIRTIME', kind: TransactionKind.airtime),
    )!;
    expect(airtime.categoryId, _airtime);
    expect(airtime.source, SuggestionSource.rules);
  });

  test('a near-exact match comes before a guess, a weaker one after', () {
    final s = _suggester([
      zawadi,
    ], model: const _Model([CategoryScore('eating_out', 0.8)]));
    // Near-exact: the sorted payee, though the model would apply too.
    expect(
      s.suggest(_entry('ZAWADI GREENS WESTLANDS'))!.source,
      SuggestionSource.similarPayee,
    );
    // Weaker: what is applied automatically today still is.
    final guess = s.suggest(_entry('ZAWADI GREENS GROCERS KILIMANI'))!;
    expect(guess.source, SuggestionSource.model);
    expect(guess.categoryId, _eatingOut);
    expect(autoApplies(guess), isTrue);

    // Against a guess that is itself only a suggestion, the sorted payee.
    final unsure = _suggester([
      zawadi,
    ], model: const _Model([CategoryScore('eating_out', 0.5)]));
    expect(
      unsure.suggest(_entry('ZAWADI GREENS GROCERS KILIMANI'))!.source,
      SuggestionSource.similarPayee,
    );
    // A word in the name is a guess too: "hotel", applied at 0.6 by the
    // rules when no model is installed.
    const tamu = SortedPayee(
      key: 'id:till:000111',
      name: 'TAMU TAMU HOTEL KILIMANI',
      categoryId: _household,
    );
    final rulesOnly = _suggester([tamu], categoriser: const RuleCategoriser());
    final like = rulesOnly.suggest(_entry('TAMU TAMU HOTEL WESTLANDS'))!;
    expect(like.categoryId, _household);
    expect(like.source, SuggestionSource.similarPayee);
    final word = rulesOnly.suggest(_entry('PENDO HOTEL WESTLANDS'))!;
    expect(word.categoryId, _eatingOut);
    expect(word.source, SuggestionSource.rules);
  });

  test('without similar payees it answers as before', () {
    final s = _suggester([
      zawadi,
    ], model: const _Model([CategoryScore('eating_out', 0.5)]));
    final before = s.suggest(
      _entry('ZAWADI GREENS WESTLANDS'),
      similar: false,
    )!;
    expect(before.source, SuggestionSource.model);
    expect(
      _suggester([zawadi])
          .suggest(_entry('ZAWADI GREENS WESTLANDS'), similar: false),
      isNull,
    );
  });

  test('the same payee is never its own match', () {
    final s = _suggester([
      zawadi,
      const SortedPayee(
        key: 'payee:7',
        name: 'Tamu Tamu',
        otherNames: ['TAMU TAMU HOTEL'],
        categoryId: _eatingOut,
      ),
      const SortedPayee(
        key: 'name:bidii hardware',
        name: 'BIDII HARDWARE',
        categoryId: _household,
      ),
    ]);
    // The same till: one transaction set by hand is not "Use for all".
    expect(s.suggest(_entry('ZAWADI GREENS KILIMANI', till: '000111')), isNull);
    // Another till with the same name is another payee.
    expect(
      s.suggest(_entry('ZAWADI GREENS KILIMANI', till: '000999'))!.percent,
      100,
    );
    // The same named payee.
    expect(s.suggest(_entry('TAMU TAMU HOTEL', payeeId: 7)), isNull);
    expect(s.suggest(_entry('TAMU TAMU HOTEL', payeeId: 8)), isNotNull);
    // A line known by its name alone, and the same name on a till.
    expect(s.suggest(_entry('Bidii Hardware')), isNull);
    expect(s.suggest(_entry('Bidii Hardware', till: '000444')), isNotNull);
  });

  test('a category that cannot be the money is passed over', () {
    final s = _suggester([
      zawadi,
      const SortedPayee(
        key: 'id:phone:0700***001',
        name: 'MFANO MOJA',
        categoryId: _ownTransfer,
      ),
      const SortedPayee(
        key: 'id:phone:0700***002',
        name: 'MFANO MBILI',
        categoryId: _moneyLent,
      ),
      const SortedPayee(
        key: 'id:paybill:1',
        name: 'KAZI SACCO PAYROLL OFFICE',
        categoryId: _salary,
      ),
    ]);
    // Money in never takes a spending category, nor money out an income.
    expect(s.suggest(_entry('ZAWADI GREENS WESTLANDS', inflow: true)), isNull);
    expect(s.suggest(_entry('KAZI SACCO PAYROLL OFFICE 2')), isNull);
    // An own transfer and money lent say what one transaction was.
    expect(s.suggest(_entry('MFANO MOJA', kind: TransactionKind.sent)), isNull);
    expect(
      s.suggest(_entry('MFANO MBILI', kind: TransactionKind.sent)),
      isNull,
    );
  });
}
