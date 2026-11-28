// What sorting a new payee like its nearest sorted match costs: building
// the index of sorted payees, looking a name up in it, reading what was
// sorted by hand from the ledger, and a whole auto-categorise run with and
// without it.
//
// HOST numbers, as in hot_paths_benchmark_test.dart: an in-memory database
// on a desktop CPU. A 2-3 GB phone is several times slower. They show the
// order of the cost and catch a lookup that turns into comparing every
// pair; they do not say how long a phone takes.
//
// Print the table:
//   flutter test test/perf/similar_payees_benchmark_test.dart --dart-define=PERF_REPORT=true
library;

import 'dart:math';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/category_suggestions_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/categoriser/similar_payees.dart';
import 'package:pesaclarity/src/domain/categoriser/suggester.dart';
import 'package:pesaclarity/src/features/categoriser/application/auto_categoriser.dart';

import 'synthetic_ledger.dart';

const _report = bool.fromEnvironment('PERF_REPORT');

/// The ledger timed: two years of a heavy user's messages.
const _transactions = 20000;
const _payees = 1500;
const _sortedByHand = 300;

/// Generous ceilings, in host milliseconds: seven times or more what each
/// took on the shared machine that set them (the index 30 ms, 5,000 new
/// names 150 to 260 ms, reading the ledger 46 ms, a new index after one
/// category is set 40 to 65 ms), so a busy machine does not fail them. A
/// whole auto-categorise run over the 20,000 transactions took 0.95 s with
/// the index and without: the two differ by less than one run does from
/// the next, so they are printed and not checked.
const _ceilings = {
  'index 500 sorted payees': 500,
  'look up 5,000 new names': 2000,
  'look up 5,000 names again': 500,
  'read what was sorted by hand': 2000,
  'index again after one category set': 2000,
};

const _runs = _report ? 5 : 2;

const _brands = [
  'ZAWADI',
  'BIDII',
  'TAMU',
  'PENDO',
  'BARAKA',
  'NEEMA',
  'FURAHA',
  'JAMBO',
  'KARIBU',
  'SAFARI',
  'TWIGA',
  'NDOVU',
  'SIMBA',
  'CHUI',
  'DUMA',
  'KIFARU',
  'NYOTA',
  'JUA',
  'MWEZI',
  'BAHARI',
  'MLIMA',
  'MTO',
  'UPEPO',
  'MVUA',
  'AMANI',
  'UHURU',
  'HEKIMA',
  'IMANI',
  'SUBIRA',
  'TUMAINI',
];
const _trades = [
  'HARDWARE',
  'BUTCHERY',
  'PHARMACY',
  'HOTEL',
  'CAFE',
  'GROCERS',
  'SALON',
  'WINES',
  'BAKERY',
  'ELECTRONICS',
  'SUPERMARKET',
  'STORES',
  'LTD',
];
const _places = [
  'KILIMANI',
  'WESTLANDS',
  'RUAKA',
  'JUJA',
  'THIKA',
  'KAREN',
  'RONGAI',
  'UMOJA',
  'KASARANI',
  'NAKURU',
];
const _given = [
  'MFANO',
  'JINA',
  'RAFIKI',
  'JIRANI',
  'MGENI',
  'MWENYEJI',
  'NDUGU',
  'DADA',
  'KAKA',
  'SHANGAZI',
];
const _family = [
  'MOJA',
  'MBILI',
  'TATU',
  'NNE',
  'TANO',
  'SITA',
  'SABA',
  'NANE',
  'TISA',
  'KUMI',
  'ISHIRINI',
  'THELATHINI',
  'AROBAINI',
  'HAMSINI',
  'SITINI',
];

/// A made-up payee name: a shop with a branch, or a person.
String _name(Random random) {
  T pick<T>(List<T> from) => from[random.nextInt(from.length)];
  return random.nextInt(3) == 0
      ? '${pick(_given)} ${pick(_family)} ${pick(_family)}'
      : '${pick(_brands)} ${pick(_brands)} ${pick(_trades)} '
            '${pick(_places)} ${random.nextInt(9) + 1}';
}

void main() {
  final results = <String, Timing>{};
  String? ledgerNote;

  tearDownAll(() {
    if (!_report) return;
    String ms(Duration? d) => d == null
        ? '-'.padLeft(9)
        : (d.inMicroseconds / 1000).toStringAsFixed(1).padLeft(9);
    // ignore: avoid_print
    print(
      '\nHost benchmark, similar payees (median ms)'
      '${ledgerNote == null ? '' : '\n$ledgerNote'}\n'
      '${'what'.padRight(40)}      wall       cpu',
    );
    for (final MapEntry(:key, :value) in results.entries) {
      // ignore: avoid_print
      print('${key.padRight(40)} ${ms(value.wall)} ${ms(value.cpu)}');
    }
  });

  void check(String name, Timing timing) {
    results[name] = timing;
    final ceiling = _ceilings[name];
    if (ceiling != null) {
      expect(
        timing.wall.inMilliseconds,
        lessThan(ceiling),
        reason: '$name took ${timing.wall.inMilliseconds} ms on this host',
      );
    }
  }

  test('index and lookups', timeout: Timeout.none, () async {
    final random = Random(7);
    final sorted = [
      for (var i = 0; i < 500; i++)
        SortedPayee(key: 'id:till:$i', name: _name(random), categoryId: i % 20),
    ];
    final everyName = [
      for (final payee in sorted) payee.name,
      for (var i = 0; i < 4000; i++) _name(random),
    ];
    final fresh = [for (var i = 0; i < 5000; i++) _name(random)];

    late SimilarPayeeIndex index;
    check(
      'index 500 sorted payees',
      await medianTime(runs: _runs, () async {
        index = SimilarPayeeIndex(sorted, allNames: everyName);
      }),
    );

    // A new index each time: nothing remembered from the last run.
    final cold = [
      for (var i = 0; i <= _runs; i++)
        SimilarPayeeIndex(sorted, allNames: everyName),
    ];
    var run = 0;
    var found = 0;
    check(
      'look up 5,000 new names',
      await medianTime(runs: _runs, () async {
        final index = cold[run++];
        found = 0;
        for (final name in fresh) {
          if (index.nearest(name) != null) found++;
        }
      }),
    );
    expect(found, greaterThan(0), reason: 'some new names have a match');
    expect(found, lessThan(fresh.length), reason: 'and some have none');

    for (final name in fresh) {
      index.nearest(name);
    }
    check(
      'look up 5,000 names again',
      await medianTime(runs: _runs, () async {
        for (final name in fresh) {
          index.nearest(name);
        }
      }),
    );
  });

  test('from the ledger', timeout: Timeout.none, () async {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = DriftCategorySuggestionsRepository(db);
    final categories = await db.select(db.categories).get();
    final expense = [
      for (final c in categories)
        if (c.type == CategoryType.expense) c.id,
    ];

    // A heavy user's ledger: every payee a till with a made-up name, the
    // first of them sorted by hand on one payment each.
    final random = Random(11);
    final at = DateTime.utc(2026, 11, 27, 9);
    final account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2025),
          ),
        );
    final names = [for (var i = 0; i < _payees; i++) _name(random)];
    final sortedYet = <int>{};
    await db.batch((b) {
      for (var i = 0; i < _transactions; i++) {
        final payee = random.nextInt(_payees);
        b.insert(
          db.transactions,
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: at.subtract(Duration(minutes: i)),
            amountMinor: 1000 + random.nextInt(300000),
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.till),
            counterpartyKind: const Value(PayeeIdentifierKind.till),
            counterpartyValue: Value('${100000 + payee}'),
            counterpartyName: Value(names[payee]),
            categoryOverrideId: Value(
              payee < _sortedByHand && sortedYet.add(payee)
                  ? expense[payee % expense.length]
                  : null,
            ),
            source: TransactionSource.sms,
          ),
        );
      }
    });
    ledgerNote =
        '$_transactions made-up transactions to $_payees payees, '
        '${sortedYet.length} of them sorted by hand';

    late SimilarPayeeIndex index;
    check(
      'read what was sorted by hand',
      await medianTime(runs: _runs, () async {
        index = await repo.watchSimilarPayees().first;
      }),
    );
    expect(index.isEmpty, isFalse);

    // What a category set by hand costs while the app is open: the query
    // again, every payee name read, and a new index.
    final indexes = <SimilarPayeeIndex>[];
    final watching = repo.watchSimilarPayees().listen(indexes.add);
    addTearDown(watching.cancel);
    while (indexes.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    var n = 0;
    check(
      'index again after one category set',
      await medianTime(runs: _runs, () async {
        final before = indexes.length;
        await db
            .into(db.transactions)
            .insert(
              TransactionsCompanion.insert(
                accountId: account,
                occurredAt: at,
                amountMinor: 5000,
                direction: TransactionDirection.outflow,
                kind: const Value(TransactionKind.till),
                counterpartyKind: const Value(PayeeIdentifierKind.till),
                counterpartyValue: Value('BENCH${++n}'),
                counterpartyName: Value('BENCH ${_brands[n % 30]} $n'),
                categoryOverrideId: Value(expense.first),
                source: TransactionSource.sms,
              ),
            );
        while (indexes.length == before) {
          await Future<void>.delayed(Duration.zero);
        }
      }),
    );

    // A whole run over the ledger, rules only, without and with the index.
    final options = [
      for (final c in categories)
        CategoryOption(id: c.id, key: c.key, type: c.type),
    ];
    Future<Timing> run(SimilarPayeeIndex? similar) =>
        medianTime(runs: _runs, () async {
          // Every transaction new again, so the index is asked for each.
          await DriftAppSettingsRepository(db)
              .writeJson(AutoCategoriser.seenUpToKey, {'id': 0});
          await AutoCategoriser(db).autoCategorise(
            CategorySuggester(
              categoriser: const RuleCategoriser(),
              categories: options,
              corrections: const {},
              similarPayees: similar,
            ),
          );
        });
    check('auto-categorise run, no index', await run(null));
    check('auto-categorise run, with index', await run(indexes.last));
    final sorted = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM transactions '
          "WHERE auto_category_source = 'similarPayee'",
        )
        .map((row) => row.read<int>('n'))
        .getSingle();
    expect(sorted, greaterThan(0), reason: 'the index sorted some of them');
  });
}
