import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/categoriser/categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/features.dart';
import 'package:pesaclarity/src/domain/categoriser/model_manifest.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/suggester.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';

/// The manifest pesaclarity-ml writes for the shipping config, without its
/// `fine_tune` block.
Map<String, Object?> manifestJson({
  int version = 1,
  int maxTokens = 8,
  List<int>? shape,
  List<String>? layout,
  int weightsFormat = 1,
}) => {
  'weights_file': 'categoriser.weights',
  'weights_sha256': 'AB' * 32,
  'weights_size_bytes': 75776,
  'weights_format_version': weightsFormat,
  'source': {
    'file': 'categoriser.onnx',
    'sha256': 'CD' * 32,
    'size_bytes': 276510,
  },
  'feature_schema_version': version,
  'feature_config': {'max_tokens': maxTokens, 'hash_buckets': 4096},
  'input': {
    'name': 'features',
    'dtype': 'int32',
    'shape': shape ?? [-1, maxTokens + 5],
  },
  'layout': layout ?? FeatureConfig(maxTokens: maxTokens).layout,
  'rayo_inputs': {
    'features': {
      'dtype': 'int32',
      'shape': [maxTokens + 5],
    },
  },
  'outputs': ['category'],
};

class FakeRuntime implements CategoriserRuntime {
  FakeRuntime(this.probs);

  final List<double> probs;
  final rows = <List<int>>[];
  var closed = false;

  @override
  int get outputSize => probs.length;

  @override
  List<double> run(List<int> row) {
    rows.add(row);
    return probs;
  }

  @override
  void close() => closed = true;
}

LedgerEntry entry({
  int id = 1,
  String? name,
  bool inflow = false,
  TransactionKind kind = TransactionKind.till,
  int? categoryId,
  PayeeIdentifierKind? idKind,
  String? idValue,
}) => LedgerEntry(
  id: id,
  accountId: 1,
  occurredAt: DateTime.utc(2026, 10, 27, 9),
  amountMinor: 144000,
  direction: inflow
      ? TransactionDirection.inflow
      : TransactionDirection.outflow,
  kind: kind,
  categoryId: categoryId,
  counterpartyName: name,
  counterpartyKind: idKind,
  counterpartyValue: idValue,
);

const options = [
  CategoryOption(id: 1, key: 'groceries', type: CategoryType.expense),
  CategoryOption(id: 2, key: 'eating_out', type: CategoryType.expense),
  CategoryOption(id: 3, key: 'salary', type: CategoryType.income),
  CategoryOption(id: 4, key: 'money_received', type: CategoryType.income),
  CategoryOption(id: 9, type: CategoryType.expense),
];

class FixedCategoriser implements Categoriser {
  FixedCategoriser(this.scores);

  final List<CategoryScore> scores;

  @override
  SuggestionSource get source => SuggestionSource.model;

  @override
  List<CategoryScore> score(CategoriserInput input) => scores;

  @override
  void close() {}
}

void main() {
  group('model manifest', () {
    test('accepts the shipping manifest', () {
      final m = ModelManifest.fromJson(manifestJson());
      expect(m.incompatibilities(), isEmpty);
      expect(m.weightsFile, 'categoriser.weights');
      expect(m.weightsSha256, 'ab' * 32);
      expect(m.weightsSizeBytes, 75776);
      expect(m.weightsFormatVersion, 1);
      expect(m.outputs, ['category']);
      expect(m.fineTune, isNull);
      expect(m.featureConfig, const FeatureConfig());
    });

    test('refuses a weights format it does not read', () {
      final m = ModelManifest.fromJson(manifestJson(weightsFormat: 2));
      expect(m.incompatibilities(), ['weights format 2; this app reads 1']);
    });

    test('refuses a model without the category output', () {
      final m = ModelManifest.fromJson({
        ...manifestJson(),
        'outputs': ['logits'],
      });
      expect(m.incompatibilities(), ['no category output']);
    });

    test('does not read the TFLite-era manifest', () {
      final old = {...manifestJson()}
        ..remove('weights_file')
        ..remove('weights_sha256')
        ..remove('weights_size_bytes')
        ..remove('weights_format_version');
      expect(
        () => ModelManifest.fromJson({
          ...old,
          'model_file': 'categoriser.tflite',
          'model_sha256': 'ab' * 32,
          'model_size_bytes': 82376,
        }),
        throwsFormatException,
      );
    });

    test('refuses a feature schema version it cannot feed', () {
      final m = ModelManifest.fromJson(manifestJson(version: 2));
      expect(m.incompatibilities().single, contains('schema version 2'));
    });

    test('refuses an input or layout that differs from the pipeline', () {
      expect(
        ModelManifest.fromJson(manifestJson(shape: [-1, 12]))
            .incompatibilities(),
        ['input shape [-1, 12]'],
      );
      expect(
        ModelManifest.fromJson(
          manifestJson(layout: const FeatureConfig().layout.reversed.toList()),
        ).incompatibilities(),
        ['feature layout differs'],
      );
    });

    test('reads another token count when the manifest says so', () {
      final m = ModelManifest.fromJson(manifestJson(maxTokens: 6));
      expect(m.incompatibilities(), isEmpty);
      expect(m.featureConfig.width, 11);
    });

    test('rejects malformed manifests and labels', () {
      expect(
        () => ModelManifest.fromJson({...manifestJson(), 'input': null}),
        throwsFormatException,
      );
      expect(
        () => ModelLabels.fromJson({
          'version': 1,
          'labels': ['a', 'a'],
        }),
        throwsFormatException,
      );
    });
  });

  group('ModelCategoriser', () {
    final labels = ModelLabels.fromJson({
      'version': 1,
      'labels': ['groceries', 'eating_out', 'salary'],
    });

    test('encodes the row and ranks labels by probability', () {
      final runtime = FakeRuntime([0.1, 0.7, 0.2]);
      final c = ModelCategoriser(
        manifest: ModelManifest.fromJson(manifestJson()),
        labels: labels,
        runtime: runtime,
      );
      // 2026-03-18 12:00 EAT, from case `till_basic`.
      final input = CategoriserInput(
        payee: 'DEMO FRESH MART TILL 000123',
        amountMinor: 120000,
        isInflow: false,
        occurredAt: DateTime.fromMillisecondsSinceEpoch(
          1773824400000,
          isUtc: true,
        ),
      );
      final scores = c.score(input);
      expect(scores.map((s) => s.key), ['eating_out', 'salary', 'groceries']);
      // Case `till_basic` in feature_vectors.v1.json.
      expect(runtime.rows.single, [
        1465,
        2153,
        3589,
        3055,
        2358,
        0,
        0,
        0,
        5,
        0,
        3,
        2,
        1,
      ]);
    });

    test('refuses labels that do not match the outputs, closing it', () {
      final runtime = FakeRuntime([0.5, 0.5]);
      expect(
        () => ModelCategoriser(
          manifest: ModelManifest.fromJson(manifestJson()),
          labels: labels,
          runtime: runtime,
        ),
        throwsA(isA<ModelRefused>()),
      );
      expect(runtime.closed, isTrue);
    });

    test('refuses a newer feature schema', () {
      expect(
        () => ModelCategoriser(
          manifest: ModelManifest.fromJson(manifestJson(version: 2)),
          labels: labels,
          runtime: FakeRuntime([0, 0, 1]),
        ),
        throwsA(isA<ModelRefused>()),
      );
    });
  });

  group('RuleCategoriser', () {
    const rules = RuleCategoriser();
    List<String> keys(
      String payee, {
      bool inflow = false,
      TransactionKind? kind,
    }) => rules
        .score(
          CategoriserInput(
            payee: payee,
            amountMinor: 5000,
            isInflow: inflow,
            occurredAt: DateTime.utc(2026),
            kind: kind,
          ),
        )
        .map((s) => s.key)
        .toList();

    test('message type settles airtime, Fuliza and charges', () {
      expect(keys('', kind: TransactionKind.airtime), ['airtime_data']);
      expect(keys('', kind: TransactionKind.fulizaRepayment), [
        'fuliza_repayment',
      ]);
      expect(keys('', kind: TransactionKind.charge), ['fees_charges']);
    });

    test('well-known payees and words', () {
      expect(keys('Naivas Juja City'), ['groceries']);
      expect(keys('KPLC PREPAID'), ['utilities']);
      expect(keys('DEMO MATATU SACCO'), ['transport']);
      expect(keys('SAMPLE SACCO DEPOSIT'), ['savings']);
      expect(keys('DEMO SNACK KIOSK'), ['snacks']);
      expect(keys('SAMPLE BAKERY'), ['snacks']);
      expect(keys('DEMO KIBANDA CAFE'), ['eating_out']);
      expect(keys('FULIZA M-PESA'), ['fuliza_repayment']);
      expect(keys('SAMPLE MOBILE LOAN'), ['loan_repayment']);
      expect(keys('DEMO EMPLOYER LTD SALARY', inflow: true), ['salary']);
      expect(keys('SAMPLE COUNTY BURSARY FUND', inflow: true), [
        'allowance_bursary',
      ]);
      expect(keys('John', inflow: true, kind: TransactionKind.received), [
        'money_received',
      ]);
      expect(keys('Unknown Business'), isEmpty);
    });

    test('well-known shops and fuel stations as statements word them', () {
      for (final (payee, key) in [
        ('Merchant Payment to NAIVAS JUJA CITY', 'groceries'),
        ('Merchant Payment to QUICK MART EXAMPLE', 'groceries'),
        ('POS Txn CARREFOUR EXAMPLE', 'groceries'),
        ('Pay Bill to 000123 - SHELL EXAMPLE', 'fuel'),
        ('Merchant Payment to RUBIS EXAMPLE', 'fuel'),
        ('TOTAL ENERGIES EXAMPLE', 'fuel'),
        ('TotalEnergies Example', 'fuel'),
        ('Merchant Payment to VIVO ENERGY EXAMPLE', 'fuel'),
      ]) {
        final scores = rules.score(
          CategoriserInput(
            payee: payee,
            amountMinor: 350000,
            isInflow: false,
            occurredAt: DateTime.utc(2026, 9, 3),
            kind: TransactionKind.bank,
          ),
        );
        expect(scores.single.key, key, reason: payee);
        expect(scores.single.confidence, knownPayeeRuleConfidence);
      }
    });

    test('transport operators and apps as statements word them', () {
      for (final payee in [
        'UBER EXAMPLE TRIP',
        'Merchant Payment to BOLT EXAMPLE',
        'POS Txn LITTLE CAB EXAMPLE',
        'Pay Bill to 000123 - FARAS EXAMPLE',
        'Pay Bill to 000456 - MADARAKA EXPRESS',
        'KENYA AIRWAYS EXAMPLE',
        'Merchant Payment to JAMBOJET EXAMPLE',
        'Pay Bill to 000789 - EXAMPLE MATATU SACCO',
        'EXAMPLE TAXI RIDES',
        'MFANO BODA RIDERS',
      ]) {
        final scores = rules.score(
          CategoriserInput(
            payee: payee,
            amountMinor: 45000,
            isInflow: false,
            occurredAt: DateTime.utc(2026, 9, 9, 7),
            kind: TransactionKind.bank,
          ),
        );
        expect(scores.single.key, 'transport', reason: payee);
        expect(scores.single.confidence, knownPayeeRuleConfidence);
      }
      expect(keys('Merchant Payment to SHELL EXAMPLE'), ['fuel']);
      expect(keys('BOLT FOOD EXAMPLE'), ['eating_out']);
      expect(keys('UBER EATS EXAMPLE'), ['eating_out']);
      expect(keys('EXAMPLE SACCO DEPOSIT'), ['savings']);
    });

    test('money in that names a salary or payroll is salary', () {
      for (final payee in [
        'EXAMPLE EMPLOYER LTD SALARY',
        'SALARY EXAMPLE COMPANY LTD',
        'PAYROLL CREDIT EXAMPLE LIMITED',
        'Pay Bill from 000123 - EXAMPLE LTD NET PAY',
        'EXAMPLE FARM WAGES',
      ]) {
        final scores = rules.score(
          CategoriserInput(
            payee: payee,
            amountMinor: 6200000,
            isInflow: true,
            occurredAt: DateTime.utc(2026, 9, 28, 9),
            kind: TransactionKind.bank,
          ),
        );
        expect(scores.single.key, 'salary', reason: payee);
        expect(scores.single.confidence, knownPayeeRuleConfidence);
      }
      // A salary advance is a loan, and money out is never salary.
      expect(keys('EXAMPLE BANK SALARY ADVANCE', inflow: true), isEmpty);
      expect(keys('EXAMPLE STAFF SALARY'), isEmpty);
    });

    test('money in from a person', () {
      bool person(String payee, TransactionKind? kind) => fromPerson(
        CategoriserInput(
          payee: payee,
          amountMinor: 150000,
          isInflow: true,
          occurredAt: DateTime.utc(2026, 9, 12, 14),
          kind: kind,
        ),
      );
      expect(person('MFANO KAMAU', TransactionKind.received), isTrue);
      expect(
        person(
          'Customer Transfer from 0700***010 - MFANO KAMAU',
          TransactionKind.bank,
        ),
        isTrue,
      );
      expect(person('Funds received from EXAMPLE ACHIENG', null), isTrue);
      // A business, a salary, a bursary or a plain bank credit is not.
      expect(person('EXAMPLE TRADERS LTD', TransactionKind.received), isFalse);
      expect(person('EXAMPLE LTD SALARY', TransactionKind.received), isFalse);
      expect(
        person('EXAMPLE COUNTY BURSARY', TransactionKind.received),
        isFalse,
      );
      expect(person('EXAMPLE KAMAU', TransactionKind.bank), isFalse);
      expect(
        fromPerson(
          CategoriserInput(
            payee: 'MFANO KAMAU',
            amountMinor: 150000,
            isInflow: false,
            occurredAt: DateTime.utc(2026, 9, 12),
            kind: TransactionKind.sent,
          ),
        ),
        isFalse,
      );
      expect(
        keys(
          'Customer Transfer from 0700***010 - MFANO KAMAU',
          inflow: true,
          kind: TransactionKind.bank,
        ),
        ['money_received'],
      );
    });

    test('a known payee is certain, a word in the name a guess', () {
      double confidence(String payee, {bool inflow = false}) => rules
          .score(
            CategoriserInput(
              payee: payee,
              amountMinor: 5000,
              isInflow: inflow,
              occurredAt: DateTime.utc(2026),
            ),
          )
          .single
          .confidence;
      expect(confidence('Naivas Juja City'), knownPayeeRuleConfidence);
      expect(confidence('KPLC PREPAID'), knownPayeeRuleConfidence);
      expect(confidence('HELB', inflow: true), knownPayeeRuleConfidence);
      expect(confidence('DEMO SUPERMARKET'), payeeRuleConfidence);
      expect(confidence('DEMO KIBANDA CAFE'), payeeRuleConfidence);
      // A known payee anywhere in the table wins over an earlier word.
      expect(keys('UBER WATER DELIVERY'), ['transport']);
      expect(keys('SAMPLE WATER NAIVAS'), ['groceries']);
    });
  });

  group('RulesFirstCategoriser', () {
    late int modelRuns;
    late RulesFirstCategoriser c;
    setUp(() {
      modelRuns = 0;
      c = RulesFirstCategoriser(
        rules: const RuleCategoriser(),
        model: _CountingCategoriser(() => modelRuns++, [
          const CategoryScore('eating_out', 0.8),
        ]),
      );
    });

    CategoriserInput input(String payee, TransactionKind? kind) =>
        CategoriserInput(
          payee: payee,
          amountMinor: 5000,
          isInflow: false,
          occurredAt: DateTime.utc(2026, 11, 19, 9),
          kind: kind,
        );

    test('the rules decide what the message type settles', () {
      for (final (kind, key) in [
        (TransactionKind.fulizaRepayment, 'fuliza_repayment'),
        (TransactionKind.airtime, 'airtime_data'),
        (TransactionKind.charge, 'fees_charges'),
      ]) {
        final scores = c.score(input('SAFARICOM', kind));
        expect(scores.single.key, key);
        expect(scores.single.confidence, kindRuleConfidence);
        expect(scores.single.source, SuggestionSource.rules);
      }
      expect(modelRuns, 0);
    });

    test('the rules decide well-known payees', () {
      for (final (payee, key) in [
        ('NAIVAS WESTLANDS', 'groceries'),
        ('KPLC PREPAID', 'utilities'),
        ('SPORTPESA', 'betting'),
      ]) {
        final scores = c.score(input(payee, TransactionKind.till));
        expect(scores.single.key, key);
        expect(scores.single.confidence, knownPayeeRuleConfidence);
        expect(scores.single.source, SuggestionSource.rules);
      }
      expect(modelRuns, 0);
      expect(
        knownPayeeRuleConfidence,
        greaterThanOrEqualTo(certainRuleConfidence),
      );
    });

    test('everything else goes to the model, payee-word guesses included', () {
      expect(
        c.score(input('DEMO UNKNOWN SHOP', TransactionKind.till)).first.key,
        'eating_out',
      );
      // `supermarket` is a word (0.6), below certainRuleConfidence.
      expect(
        c.score(input('DEMO SUPERMARKET', TransactionKind.till)).first.key,
        'eating_out',
      );
      expect(modelRuns, 2);
      expect(kindRuleConfidence, greaterThanOrEqualTo(certainRuleConfidence));
      expect(payeeRuleConfidence, lessThan(certainRuleConfidence));
    });

    test('money from a person is one of the received categories', () {
      final people = RulesFirstCategoriser(
        rules: const RuleCategoriser(),
        model: FixedCategoriser([
          const CategoryScore('business_income', 0.5),
          const CategoryScore('support_received', 0.3),
          const CategoryScore('gifts_received', 0.1),
          const CategoryScore('salary', 0.1),
        ]),
      );
      CategoriserInput money(String payee, TransactionKind kind) =>
          CategoriserInput(
            payee: payee,
            amountMinor: 500000,
            isInflow: true,
            occurredAt: DateTime.utc(2026, 9, 3, 19),
            kind: kind,
          );
      final scores = people.score(
        money(
          'Customer Transfer from 0700***011 - EXAMPLE ACHIENG',
          TransactionKind.bank,
        ),
      );
      expect(scores.map((s) => s.key), ['support_received', 'gifts_received']);
      expect(scores.first.confidence, closeTo(0.75, 1e-9));
      // A business keeps the model's answer.
      expect(
        people
            .score(money('EXAMPLE AGENCIES LTD', TransactionKind.received))
            .first
            .key,
        'business_income',
      );
      // Without a received category from the model, the rules' guess.
      final none = RulesFirstCategoriser(
        rules: const RuleCategoriser(),
        model: FixedCategoriser([const CategoryScore('salary', 0.9)]),
      );
      expect(
        none.score(money('MFANO KAMAU', TransactionKind.received)).single.key,
        'money_received',
      );
    });

    test('the suggestion says which one it came from', () {
      final s = CategorySuggester(
        categoriser: RulesFirstCategoriser(
          rules: const RuleCategoriser(),
          model: FixedCategoriser([const CategoryScore('groceries', 0.7)]),
        ),
        categories: [
          ...options,
          const CategoryOption(
            id: 5,
            key: 'airtime_data',
            type: CategoryType.expense,
          ),
        ],
        corrections: {'name:my airtime shop': 2, 'name:naivas ruaka': 2},
      );
      final airtime = s.suggest(entry(kind: TransactionKind.airtime))!;
      expect(airtime.key, 'airtime_data');
      expect(airtime.source, SuggestionSource.rules);
      expect(autoApplies(airtime), isTrue);
      final shop = s.suggest(entry(name: 'Demo Unknown Shop'))!;
      expect(shop.key, 'groceries');
      expect(shop.source, SuggestionSource.model);
      final naivas = s.suggest(entry(name: 'Naivas Juja'))!;
      expect(naivas.key, 'groceries');
      expect(naivas.source, SuggestionSource.rules);
      expect(
        s.suggest(entry(name: 'Demo Supermarket'))!.source,
        SuggestionSource.model,
      );
      // The person's own choice still comes first.
      final mine = s.suggest(entry(name: 'Naivas Ruaka'))!;
      expect(mine.categoryId, 2);
      expect(mine.source, SuggestionSource.correction);
      final chosen = s.suggest(
        entry(name: 'My Airtime Shop', kind: TransactionKind.airtime),
      )!;
      expect(chosen.categoryId, 2);
      expect(chosen.source, SuggestionSource.correction);
    });
  });

  group('CategorySuggester', () {
    test("the person's choice for the payee wins over the model", () {
      final s = CategorySuggester(
        categoriser: FixedCategoriser([const CategoryScore('groceries', 0.9)]),
        categories: options,
        corrections: {'name:tamu tamu hotel': 9},
      );
      final suggestion = s.suggest(entry(name: 'TAMU TAMU Hotel'))!;
      expect(suggestion.categoryId, 9);
      expect(suggestion.source, SuggestionSource.correction);
      expect(suggestion.percent, 100);

      final other = s.suggest(entry(name: 'Naivas'))!;
      expect(other.categoryId, 1);
      expect(other.source, SuggestionSource.model);
      expect(other.percent, 90);
    });

    test('identifier keys come before name keys', () {
      final e = entry(
        name: 'John',
        idKind: PayeeIdentifierKind.phone,
        idValue: '0700***000',
      );
      expect(payeeKeys(e), ['id:phone:0700***000', 'name:john']);
      final s = CategorySuggester(
        categoriser: const RuleCategoriser(),
        categories: options,
        corrections: {'id:phone:0700***000': 2, 'name:john': 1},
      );
      expect(s.suggest(e)!.categoryId, 2);
    });

    test("a choice for a person's name on another number is asked", () {
      // "Use for all" on JOHN on 0700***000 keeps it for the number and the
      // name; another JOHN on another phone may be someone else.
      final s = CategorySuggester(
        categoriser: FixedCategoriser([const CategoryScore('groceries', 0.9)]),
        categories: options,
        corrections: {'id:phone:0700***000': 2, 'name:john': 2},
      );
      final other = entry(
        name: 'John',
        idKind: PayeeIdentifierKind.phone,
        idValue: '0700***009',
      );
      final asked = s.suggest(other)!;
      expect(asked.categoryId, 2);
      expect(asked.source, SuggestionSource.similarPayee);
      expect(asked.otherNumber, isTrue);
      expect(asked.like, 'John');
      expect(asked.likeNumber, isNull);
      expect(asked.percent, 60);
      expect(autoApplies(asked), isFalse);

      // The same number printed in full is theirs as before.
      final same = s.suggest(
        entry(
          name: 'John',
          idKind: PayeeIdentifierKind.phone,
          idValue: '0700123000',
        ),
      )!;
      expect(same.source, SuggestionSource.correction);
      expect(autoApplies(same), isTrue);
    });

    test('a name choice still sorts a business and a name alone', () {
      final s = CategorySuggester(
        categoriser: const RuleCategoriser(),
        categories: options,
        corrections: {'name:tamu tamu hotel': 9, 'name:john': 2},
      );
      // Another till of the same name.
      final till = s.suggest(
        entry(
          name: 'TAMU TAMU HOTEL',
          idKind: PayeeIdentifierKind.till,
          idValue: 'TAMU TAMU HOTEL 2',
        ),
      )!;
      expect(till.source, SuggestionSource.correction);
      expect(autoApplies(till), isTrue);
      // A message that prints the name and no number.
      final nameOnly = s.suggest(entry(name: 'John'))!;
      expect(nameOnly.source, SuggestionSource.correction);
      expect(autoApplies(nameOnly), isTrue);
    });

    test('two choices for numbers that could both be it are asked', () {
      final s = CategorySuggester(
        categoriser: const RuleCategoriser(),
        categories: options,
        corrections: {
          'id:phone:0700000001': 1,
          'id:phone:0700999001': 2,
          'name:john': 2,
        },
      );
      // 0700***001 could be either: it never guesses between them.
      final masked = s.suggest(
        entry(
          name: 'John',
          idKind: PayeeIdentifierKind.phone,
          idValue: '0700***001',
        ),
      )!;
      expect(masked.otherNumber, isTrue);
      expect(autoApplies(masked), isFalse);
    });

    test('skips labels that do not fit the direction or are missing', () {
      final s = CategorySuggester(
        categoriser: FixedCategoriser([
          const CategoryScore('salary', 0.6),
          const CategoryScore('rent', 0.3),
          const CategoryScore('eating_out', 0.31),
        ]),
        categories: options,
        corrections: const {},
      );
      final suggestion = s.suggest(entry(name: 'Demo'))!;
      expect(suggestion.key, 'eating_out');
      expect(suggestion.confidence, 0.31);
    });

    test('shows nothing below the confidence floor', () {
      final s = CategorySuggester(
        categoriser: FixedCategoriser([const CategoryScore('groceries', 0.2)]),
        categories: options,
        corrections: const {},
      );
      expect(s.suggest(entry(name: 'Demo')), isNull);
    });

    test('only lines that a category is for need one', () {
      expect(needsCategory(entry(name: 'Naivas')), isTrue);
      expect(needsCategory(entry(name: 'Naivas', categoryId: 1)), isFalse);
      expect(
        needsCategory(entry(kind: TransactionKind.fulizaDraw, inflow: true)),
        isFalse,
      );
      expect(
        needsCategory(entry(kind: TransactionKind.reversal, inflow: true)),
        isFalse,
      );
    });
  });
}

class _CountingCategoriser implements Categoriser {
  _CountingCategoriser(this.onScore, this.scores);

  final void Function() onScore;
  final List<CategoryScore> scores;

  @override
  SuggestionSource get source => SuggestionSource.model;

  @override
  List<CategoryScore> score(CategoriserInput input) {
    onScore();
    return scores;
  }

  @override
  void close() {}
}
