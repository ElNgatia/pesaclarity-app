import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/categoriser/categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/similar_payees.dart';
import 'package:pesaclarity/src/domain/categoriser/suggester.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/payees/payee_identifier.dart';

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
  String? phone,
  String? account,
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
  counterpartyKind: till != null
      ? PayeeIdentifierKind.till
      : phone != null
      ? PayeeIdentifierKind.phone
      : account != null
      ? PayeeIdentifierKind.account
      : null,
  counterpartyValue: till ?? phone ?? account,
);

/// A payment sent to a person, as M-Pesa's "sent to" reads.
LedgerEntry _sent(String name, {String? phone, int? payeeId}) =>
    _entry(name, kind: TransactionKind.sent, phone: phone, payeeId: payeeId);

PayeeIdentifier _phone(String value) =>
    PayeeIdentifier.stored(PayeeIdentifierKind.phone, value);

const _groceries = 1;
const _eatingOut = 2;
const _salary = 3;
const _airtime = 5;
const _rent = 6;
const _household = 11;
const _ownTransfer = 20;
const _moneyLent = 21;

const _categories = [
  CategoryOption(id: _groceries, key: 'groceries', type: CategoryType.expense),
  CategoryOption(id: _eatingOut, key: 'eating_out', type: CategoryType.expense),
  CategoryOption(id: _salary, key: 'salary', type: CategoryType.income),
  CategoryOption(id: _airtime, key: 'airtime_data', type: CategoryType.expense),
  CategoryOption(id: _rent, key: 'rent', type: CategoryType.expense),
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
    // Another till with the same name is another payee, and a business's:
    // sorted like it (a person's is asked, below).
    final till = s.suggest(_entry('ZAWADI GREENS KILIMANI', till: '000999'))!;
    expect(till.percent, 100);
    expect(till.otherNumber, isFalse);
    expect(autoApplies(till), isTrue);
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

  group('the same name on another number', () {
    /// JOHN KAMAU on one phone, sorted by hand as rent.
    const kamau = SortedPayee(
      key: 'id:phone:0700***001',
      name: 'JOHN KAMAU',
      categoryId: _rent,
      numbers: [
        PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001'),
      ],
    );

    test('a person on another number is asked, never sorted by it', () {
      final s = _suggester([kamau]);
      final asked = s.suggest(_sent('JOHN KAMAU', phone: '0700***002'))!;
      expect(asked.categoryId, _rent);
      expect(asked.source, SuggestionSource.similarPayee);
      expect(asked.otherNumber, isTrue);
      expect(asked.like, 'JOHN KAMAU');
      expect(asked.likeNumber, _phone('0700***001'));
      expect(asked.percent, 60);
      expect(autoApplies(asked), isFalse);
      // Money in from them too.
      final inflow = _suggester([
        const SortedPayee(
          key: 'id:phone:0700***001',
          name: 'JOHN KAMAU',
          categoryId: _salary,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001'),
          ],
        ),
      ]);
      final received = inflow.suggest(
        _entry(
          'JOHN KAMAU',
          inflow: true,
          kind: TransactionKind.received,
          phone: '0700***002',
        ),
      )!;
      expect(received.otherNumber, isTrue);
      expect(autoApplies(received), isFalse);
    });

    test('it is asked before a guess that would apply', () {
      final s = _suggester([
        kamau,
      ], model: const _Model([CategoryScore('eating_out', 0.8)]));
      final asked = s.suggest(_sent('JOHN KAMAU', phone: '0700***002'))!;
      expect(asked.otherNumber, isTrue);
      expect(asked.categoryId, _rent);
      // Without a sorted payee of that name, the guess as before.
      expect(
        s.suggest(_sent('MFANO MOJA', phone: '0700***002'))!.source,
        SuggestionSource.model,
      );
    });

    test('the same number printed another way is the same person', () {
      final s = _suggester([kamau]);
      // M-Pesa masks the number in one message and not in another.
      final same = s.suggest(_sent('JOHN KAMAU', phone: '0700123001'))!;
      expect(same.otherNumber, isFalse);
      expect(same.percent, 100);
      expect(autoApplies(same), isTrue);
    });

    test("a named payee's numbers are all theirs", () {
      final s = _suggester([
        const SortedPayee(
          key: 'payee:4',
          name: 'John Kamau',
          otherNames: ['JOHN KAMAU'],
          categoryId: _rent,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001'),
            PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***003'),
          ],
        ),
      ]);
      expect(
        autoApplies(s.suggest(_sent('JOHN KAMAU', phone: '0700***003'))),
        isTrue,
      );
      final other = s.suggest(_sent('JOHN KAMAU', phone: '0700***002'))!;
      expect(other.otherNumber, isTrue);
      expect(other.like, 'John Kamau');
      expect(other.likeNumber, _phone('0700***001'));
    });

    test('two named payees of the same name are two people', () {
      final s = _suggester([
        const SortedPayee(
          key: 'payee:4',
          name: 'John Kamau',
          categoryId: _rent,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***001'),
          ],
        ),
      ]);
      final asked = s.likeSortedPayee(
        _sent('JOHN KAMAU', phone: '0700***002', payeeId: 5),
      )!;
      expect(asked.otherNumber, isTrue);
      expect(autoApplies(asked), isFalse);
    });

    test('a bank account is a person unless its name is a business', () {
      final s = _suggester([
        const SortedPayee(
          key: 'id:account:0100****1111',
          name: 'MARY ATIENO',
          categoryId: _rent,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.account, '0100****1111'),
          ],
        ),
        const SortedPayee(
          key: 'id:account:0100****3333',
          name: 'MFANO HOMES LTD',
          categoryId: _rent,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.account, '0100****3333'),
          ],
        ),
      ]);
      final person = s.suggest(
        _entry(
          'MARY ATIENO',
          kind: TransactionKind.bank,
          account: '0100****2222',
        ),
      )!;
      expect(person.otherNumber, isTrue);
      expect(person.likeNumber!.shortLabel, '···1111');
      final business = s.suggest(
        _entry(
          'MFANO HOMES LTD',
          kind: TransactionKind.bank,
          account: '0100****4444',
        ),
      )!;
      expect(business.otherNumber, isFalse);
      expect(autoApplies(business), isTrue);
    });

    test('a till or paybill of the same name goes as before', () {
      final s = _suggester([kamau]);
      // A business's payment, named like a person sorted on a phone.
      final shop = s.suggest(_entry('JOHN KAMAU', till: 'JOHN KAMAU'))!;
      expect(shop.otherNumber, isFalse);
      expect(autoApplies(shop), isTrue);
    });

    test('a name with no number, on either side, goes as before', () {
      // The payment's message prints a name only (a Pochi la Biashara).
      final s = _suggester([kamau]);
      final nameOnly = s.suggest(_sent('JOHN KAMAU'))!;
      expect(nameOnly.otherNumber, isFalse);
      expect(nameOnly.percent, 100);
      // The payee sorted was known by its name only.
      final sortedByName = _suggester([
        const SortedPayee(
          key: 'name:john kamau',
          name: 'JOHN KAMAU',
          categoryId: _rent,
        ),
      ]);
      final onPhone = sortedByName.suggest(
        _sent('JOHN KAMAU', phone: '0700***002'),
      )!;
      expect(onPhone.otherNumber, isFalse);
      expect(autoApplies(onPhone), isTrue);
    });

    test('"Use for all" for the name on another number is asked', () {
      // Two people of the same name, sorted differently; "Use for all" was
      // last used for the one on 0700***003.
      final s = _suggester(
        [
          kamau,
          const SortedPayee(
            key: 'id:phone:0700***003',
            name: 'JOHN KAMAU',
            categoryId: _household,
            numbers: [
              PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0700***003'),
            ],
          ),
        ],
        corrections: {
          'id:phone:0700***003': _household,
          'name:john kamau': _household,
        },
      );
      final asked = s.suggest(_sent('JOHN KAMAU', phone: '0700***002'))!;
      expect(asked.categoryId, _household);
      expect(asked.otherNumber, isTrue);
      expect(asked.likeNumber, _phone('0700***003'));
      expect(autoApplies(asked), isFalse);
      // Their own number is theirs.
      final own = s.suggest(_sent('JOHN KAMAU', phone: '0700***003'))!;
      expect(own.source, SuggestionSource.correction);
    });

    test('a weaker match on another number is "Like" as before', () {
      final s = _suggester([kamau]);
      final weaker = s.suggest(
        _sent('JOHN KAMAU KARIUKI', phone: '0700***002'),
      )!;
      expect(weaker.otherNumber, isFalse);
      expect(weaker.percent, 67);
      expect(autoApplies(weaker), isFalse);
    });

    test('another branch of a shop, alike but not the same name, is applied '
        'as before', () {
      // A shop paid by bank account, with no business word in its name.
      final byAccount =
          _suggester([
            const SortedPayee(
              key: 'id:account:0100****1111',
              name: 'MFANO DUKA KILIMANI',
              categoryId: _groceries,
              numbers: [
                PayeeIdentifier.stored(
                  PayeeIdentifierKind.account,
                  '0100****1111',
                ),
              ],
            ),
          ]).suggest(
            _entry(
              'MFANO DUKA WESTLANDS',
              kind: TransactionKind.sent,
              account: '0100****2222',
            ),
          )!;
      expect(byAccount.otherNumber, isFalse);
      expect(byAccount.like, 'MFANO DUKA KILIMANI');
      expect(byAccount.percent, 90);
      expect(autoApplies(byAccount), isTrue);

      // And one paid by phone.
      final byPhone = _suggester([
        const SortedPayee(
          key: 'id:phone:0711***111',
          name: 'ZAWADI GREENS KILIMANI',
          categoryId: _groceries,
          numbers: [
            PayeeIdentifier.stored(PayeeIdentifierKind.phone, '0711***111'),
          ],
        ),
      ]).suggest(_sent('ZAWADI GREENS WESTLANDS', phone: '0722***222'))!;
      expect(byPhone.otherNumber, isFalse);
      expect(byPhone.like, 'ZAWADI GREENS KILIMANI');
      expect(autoApplies(byPhone), isTrue);
    });
  });
}
