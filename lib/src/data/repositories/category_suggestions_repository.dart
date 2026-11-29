import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/categoriser/features.dart';
import '../../domain/categoriser/learning.dart';
import '../../domain/categoriser/similar_payees.dart';
import '../../domain/categoriser/suggester.dart';
import '../../domain/categoriser/use_for_all.dart';
import '../../domain/ledger/ledger_entry.dart';
import '../../domain/payees/payee_identifier.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';

/// The person's category choices: corrections the suggester reads first,
/// and a log of confirmations kept on the phone for learning.
abstract interface class CategorySuggestionsRepository {
  /// Category ids by payee key (see `payeeKeys`).
  Stream<Map<String, int>> watchCorrections();

  /// Sets [entry]'s category to [categoryId], for that transaction only,
  /// and logs whether it matched [suggestion].
  Future<void> confirm(
    LedgerEntry entry, {
    required int categoryId,
    required DateTime at,
    CategorySuggestion? suggestion,
  });

  /// "Use it for all": [categoryId] becomes [entry]'s payee's category, so
  /// their other transactions not set by hand take it, and it is
  /// remembered for later ones from them. Says how many changed, and puts
  /// back what was there on undo.
  Future<UseForAll> useForPayee(
    LedgerEntry entry, {
    required int categoryId,
    required DateTime at,
  });

  /// [categoryId] becomes payee [payeeId]'s category, for their
  /// transactions not set by hand and later ones, and [chosenOn], the
  /// transaction it was chosen on, follows the payee again. Says how many
  /// changed, and on undo puts back the payee's category and [chosenOn]'s,
  /// unless the person has set them since.
  Future<UseForAll> setPayeeCategory(
    int payeeId,
    int categoryId, {
    int? chosenOn,
  });

  /// Confirmations whose category has a categoriser key, oldest first.
  Future<List<TrainingExample>> trainingExamples();

  /// The payees the person has sorted by hand in this space, indexed for
  /// finding the one most like a new payee. A new index follows whenever
  /// what it was built from changes: a category set by hand or taken off,
  /// a payee's category, or a sorted payee's name.
  ///
  /// It learns from the category of a payee (their default, or "Use for
  /// all") and from the category set on a transaction read from a message
  /// or a statement, never from a category the app assigned.
  Stream<SimilarPayeeIndex> watchSimilarPayees();
}

class DriftCategorySuggestionsRepository
    implements CategorySuggestionsRepository {
  DriftCategorySuggestionsRepository(this._db);

  final AppDatabase _db;

  @override
  Stream<Map<String, int>> watchCorrections() => _db
      .select(_db.categoryCorrections)
      .watch()
      .map((rows) => {for (final r in rows) r.payeeKey: r.categoryId});

  @override
  Future<void> confirm(
    LedgerEntry entry, {
    required int categoryId,
    required DateTime at,
    CategorySuggestion? suggestion,
  }) => _db.transaction(() async {
    final updated =
        await (_db.update(
          _db.transactions,
        )..where((t) => t.id.equals(entry.id))).write(
          TransactionsCompanion(categoryOverrideId: Value(categoryId)),
        );
    if (updated == 0) {
      throw ArgumentError.value(entry.id, 'entry', 'transaction not found');
    }
    await _db
        .into(_db.categoryConfirmations)
        .insert(
          CategoryConfirmationsCompanion.insert(
            transactionId: Value(entry.id),
            categoryId: categoryId,
            suggestedCategoryId: Value(suggestion?.categoryId),
            suggestedConfidence: Value(suggestion?.confidence),
            suggestionSource: Value(suggestion?.source),
            accepted: suggestion?.categoryId == categoryId,
            features: encodeFeatures(categoriserInput(entry).features)
                .join(','),
            featureSchemaVersion: featureSchemaVersion,
            confirmedAt: at,
          ),
        );
  });

  @override
  Future<UseForAll> useForPayee(
    LedgerEntry entry, {
    required int categoryId,
    required DateTime at,
  }) => _db.transaction(() async {
    final keys = payeeKeys(entry);
    final c = _db.categoryCorrections;
    final corrections = {
      for (final row in await (_db.select(
        c,
      )..where((r) => r.payeeKey.isIn(keys))).get())
        row.payeeKey: row,
    };
    for (final key in keys) {
      await _db
          .into(_db.categoryCorrections)
          .insertOnConflictUpdate(
            CategoryCorrectionsCompanion.insert(
              payeeKey: key,
              categoryId: categoryId,
              updatedAt: at,
            ),
          );
    }
    final t = _db.transactions;
    final kind = entry.counterpartyKind;
    final value = entry.counterpartyValue;
    final payeeId = entry.payeeId;
    final same = payeeId != null
        ? t.payeeId.equals(payeeId)
        : kind != null && value != null
        ? t.payeeId.isNull() &
              t.counterpartyKind.equalsValue(kind) &
              t.counterpartyValue.equals(value)
        : null;
    final shownBefore = same == null
        ? const <int, int?>{}
        : await shownCategories(_db, same);
    var followed = const <TransactionRecord>[];
    if (same != null) {
      followed = await (_db.select(
        t,
      )..where((t) => same & t.categoryOverrideId.isNull())).get();
      await (_db.update(
        t,
      )..where((t) => same & t.categoryOverrideId.isNull())).write(
        TransactionsCompanion(
          autoCategoryId: Value(categoryId),
          autoCategorySource: const Value(SuggestionSource.correction),
          autoCategoryConfidence: const Value(1.0),
        ),
      );
    }
    final payee = payeeId == null
        ? null
        : await (_db.select(
            _db.payees,
          )..where((p) => p.id.equals(payeeId))).getSingleOrNull();
    if (payeeId != null) {
      await (_db.update(_db.payees)..where((p) => p.id.equals(payeeId))).write(
        PayeesCompanion(defaultCategoryId: Value(categoryId)),
      );
    }
    final shownAfter = same == null
        ? const <int, int?>{}
        : await shownCategories(_db, same);
    return UseForAll(
      changed: changedCategories(shownBefore, shownAfter),
      undo: () => _db.transaction(() async {
        // Only what is still as Use for all left it: a choice made since
        // stays.
        for (final key in keys) {
          final left = c.payeeKey.equals(key) & c.categoryId.equals(categoryId);
          if (corrections[key] case final old?) {
            await (_db.update(c)..where((_) => left)).write(old);
          } else {
            await (_db.delete(c)..where((_) => left)).go();
          }
        }
        // A category set by hand since then stays.
        for (final row in followed) {
          await (_db.update(t)..where(
                (t) => t.id.equals(row.id) & t.categoryOverrideId.isNull(),
              ))
              .write(
                TransactionsCompanion(
                  autoCategoryId: Value(row.autoCategoryId),
                  autoCategorySource: Value(row.autoCategorySource),
                  autoCategoryConfidence: Value(row.autoCategoryConfidence),
                ),
              );
        }
        if (payee != null) {
          await _putBack(payee, categoryId);
        }
      }),
    );
  });

  /// Gives [payee] back its category, unless it is no longer [left], the
  /// one Use for all gave it.
  Future<void> _putBack(Payee payee, int left) =>
      (_db.update(_db.payees)..where(
            (p) => p.id.equals(payee.id) & p.defaultCategoryId.equals(left),
          ))
          .write(
            PayeesCompanion(defaultCategoryId: Value(payee.defaultCategoryId)),
          );

  @override
  Future<UseForAll> setPayeeCategory(
    int payeeId,
    int categoryId, {
    int? chosenOn,
  }) => _db.transaction(() async {
    final payees = _db.payees;
    final t = _db.transactions;
    final payee = await (_db.select(
      payees,
    )..where((p) => p.id.equals(payeeId))).getSingle();
    final theirs = t.payeeId.equals(payeeId);
    final before = await shownCategories(_db, theirs);
    await (_db.update(payees)..where((p) => p.id.equals(payeeId))).write(
      PayeesCompanion(defaultCategoryId: Value(categoryId)),
    );
    final chosen = chosenOn == null
        ? null
        : await (_db.select(
            t,
          )..where((t) => t.id.equals(chosenOn))).getSingleOrNull();
    if (chosen != null) {
      await (_db.update(t)..where((t) => t.id.equals(chosen.id))).write(
        const TransactionsCompanion(categoryOverrideId: Value(null)),
      );
    }
    return UseForAll(
      changed: changedCategories(before, await shownCategories(_db, theirs)),
      undo: () => _db.transaction(() async {
        await _putBack(payee, categoryId);
        // Unless the person has set it by hand since.
        if (chosen != null) {
          await (_db.update(t)..where(
                (t) => t.id.equals(chosen.id) & t.categoryOverrideId.isNull(),
              ))
              .write(
                TransactionsCompanion(
                  categoryOverrideId: Value(chosen.categoryOverrideId),
                ),
              );
        }
      }),
    );
  });

  @override
  Future<List<TrainingExample>> trainingExamples() async {
    final c = _db.categoryConfirmations;
    final rows =
        await (_db.select(c).join([
                innerJoin(
                  _db.categories,
                  _db.categories.id.equalsExp(c.categoryId),
                ),
              ])
              ..where(_db.categories.key.isNotNull())
              ..orderBy([OrderingTerm.asc(c.confirmedAt)]))
            .get();
    return [
      for (final row in rows)
        TrainingExample(
          features: [
            for (final v in row.readTable(c).features.split(',')) int.parse(v),
          ],
          label: row.readTable(_db.categories).key!,
          featureSchemaVersion: row.readTable(c).featureSchemaVersion,
        ),
    ];
  }

  @override
  Stream<SimilarPayeeIndex> watchSimilarPayees() => _db
      .customSelect(
        // Each payee's transactions with a category set by hand, by the
        // name printed and the category.
        'SELECT t.payee_id, t.counterparty_kind AS party_kind, '
        't.counterparty_value AS party_value, '
        't.counterparty_name AS party_name, '
        't.category_override_id AS category, COUNT(*) AS uses '
        'FROM transactions t '
        'WHERE t.category_override_id IS NOT NULL AND $_setByHand '
        'GROUP BY t.payee_id, t.counterparty_kind, t.counterparty_value, '
        't.counterparty_name, t.category_override_id',
        readsFrom: {
          _db.transactions,
          _db.payees,
          _db.payeeIdentifiers,
          _db.categoryCorrections,
          _db.categories,
        },
      )
      .watch()
      .asyncMap(_sortedPayees)
      // New messages change the tables but seldom what was sorted by hand.
      // The index, and the read of every payee name it needs, are made
      // again only when that changes.
      .distinct(listEquals)
      .asyncMap(_index);

  /// A category on a transaction that the person set there: not on money
  /// typed in or made by the app (a sale, money between spaces), not on an
  /// own transfer, and not what Lent and borrowed or a debt filed.
  static const _setByHand =
      "t.source <> 'manual' AND t.transfer_pair_id IS NULL "
      'AND t.transfer_account_id IS NULL AND t.lent_loan_id IS NULL '
      'AND t.debt_id IS NULL AND t.link_id IS NULL '
      "AND (t.kind IS NULL OR t.kind NOT IN ('correction', 'reversal'))";

  Future<List<SortedPayee>> _sortedPayees(List<QueryRow> rows) async {
    final payees = {
      for (final p in await _db.select(_db.payees).get()) p.id: p,
    };
    final corrections = {
      for (final c in await _db.select(_db.categoryCorrections).get())
        c.payeeKey: c.categoryId,
    };
    final identifiers = <int, List<PayeeIdentifier>>{};
    for (final row in await _db.select(_db.payeeIdentifiers).get()) {
      (identifiers[row.payeeId] ??= []).add(
        PayeeIdentifier.stored(row.kind, row.value),
      );
    }
    final found = <String, _Sorting>{};
    // A named payee is known by every number it was given.
    _Sorting sortingOf(String key, Payee? payee) =>
        found[key] ??= _Sorting(payee)
          ..numbers.addAll(identifiers[payee?.id] ?? const []);
    for (final row in rows) {
      final payee = payees[row.read<int?>('payee_id')];
      final kind = row.read<String?>('party_kind');
      final value = row.read<String?>('party_value');
      final name = row.read<String?>('party_name');
      // Who it is, as `payeeKeys` says it, most specific first.
      final key = payee != null
          ? 'payee:${payee.id}'
          : kind != null && value != null
          ? 'id:$kind:$value'
          : name != null
          ? _nameKey(name)
          : null;
      if (key == null) continue;
      final uses = row.read<int>('uses');
      final sorting = sortingOf(key, payee);
      final number = PayeeIdentifierKind.values.asNameMap()[kind];
      if (number != null && value != null) {
        sorting.numbers.add(PayeeIdentifier.stored(number, value));
      }
      if (name != null) {
        sorting.names[name] = (sorting.names[name] ?? 0) + uses;
      }
      final category = row.read<int?>('category');
      if (category != null) {
        sorting.votes[category] = (sorting.votes[category] ?? 0) + uses;
      }
    }
    for (final payee in payees.values) {
      if (payee.defaultCategoryId != null) {
        sortingOf('payee:${payee.id}', payee);
      }
    }
    // "Use for all" for a name no transaction above carries any more.
    final known = {
      for (final sorting in found.values) ...[
        if (sorting.payee != null) _nameKey(sorting.payee!.displayName),
        for (final name in sorting.names.keys) _nameKey(name),
      ],
    };
    for (final key in corrections.keys) {
      if (!key.startsWith(_namePrefix) || known.contains(key)) continue;
      final name = [
        for (final word in key.substring(_namePrefix.length).split(' '))
          if (word != numToken && word != phoneToken) word.toUpperCase(),
      ].join(' ');
      if (name.isNotEmpty) found[key] = _Sorting(null)..names[name] = 1;
    }

    final sorted = <SortedPayee>[];
    for (final MapEntry(:key, value: sorting) in found.entries) {
      // Their money has meant different things: no one category to pass on.
      if (sorting.payee?.askPurpose ?? false) continue;
      final category =
          sorting.payee?.defaultCategoryId ??
          corrections[key] ??
          sorting.mostChosen;
      if (category == null) continue;
      final names = sorting.names.keys.toList()
        ..sort((a, b) {
          final byUses = sorting.names[b]!.compareTo(sorting.names[a]!);
          return byUses != 0 ? byUses : a.compareTo(b);
        });
      final name = sorting.payee?.displayName ?? names.removeAt(0);
      sorted.add(
        SortedPayee(
          key: key,
          name: name,
          otherNames: names,
          categoryId: category,
          numbers: sorting.numbers.toList()
            ..sort((a, b) => a.toString().compareTo(b.toString())),
        ),
      );
    }
    return sorted..sort((a, b) => a.key.compareTo(b.key));
  }

  /// Indexes [sorted] with every payee name in this space: how common a
  /// word is among them all is what it weighs, and a payee with a category
  /// is known by each name messages print for it.
  Future<SimilarPayeeIndex> _index(List<SortedPayee> sorted) async {
    final t = _db.transactions;
    final printed = <String, List<String>>{};
    final names = {
      for (final payee in await _db.select(_db.payees).get()) payee.displayName,
    };
    final rows =
        await (_db.selectOnly(t)
              ..addColumns([t.payeeId, t.counterpartyName])
              ..where(t.counterpartyName.isNotNull())
              ..groupBy([t.payeeId, t.counterpartyName]))
            .get();
    for (final row in rows) {
      final name = row.read(t.counterpartyName)!;
      names.add(name);
      final payeeId = row.read(t.payeeId);
      if (payeeId != null) (printed['payee:$payeeId'] ??= []).add(name);
    }
    return SimilarPayeeIndex([
      for (final payee in sorted)
        switch (printed[payee.key]) {
          null => payee,
          final others => SortedPayee(
            key: payee.key,
            name: payee.name,
            categoryId: payee.categoryId,
            otherNames: {...payee.otherNames, ...others}.toList(),
            numbers: payee.numbers,
          ),
        },
    ], allNames: names);
  }
}

/// The category each transaction matching [where] shows, by id
/// ([shownCategory]): null for Uncategorised.
Future<Map<int, int?>> shownCategories(
  AppDatabase db,
  Expression<bool> where,
) async {
  final t = db.transactions;
  final p = db.payees;
  final rows = await (db.select(t).join([
    leftOuterJoin(p, p.id.equalsExp(t.payeeId)),
  ])..where(where)).get();
  return {
    for (final row in rows)
      row.readTable(t).id: _shown(row.readTable(t), row.readTableOrNull(p)),
  };
}

int? _shown(TransactionRecord t, Payee? payee) => shownCategory(
  categoryOverrideId: t.categoryOverrideId,
  autoCategoryId: t.autoCategoryId,
  isInflow: t.direction == TransactionDirection.inflow,
  payeeCategoryId: payee?.defaultCategoryId,
  payeeAsksPurpose: payee?.askPurpose ?? false,
);

const _namePrefix = 'name:';

/// The key `payeeKeys` gives a payee known by its name alone.
String _nameKey(String name) => '$_namePrefix${tokenise(name).join(' ')}';

/// What the person's choices say about one payee, while it is gathered.
class _Sorting {
  _Sorting(this.payee);

  /// The named payee, when it is one.
  final Payee? payee;

  /// The names messages print for it, with how many transactions carry
  /// each.
  final names = <String, int>{};

  /// How many of its transactions the person set to each category.
  final votes = <int, int>{};

  /// The numbers it is known by: its transactions' and a named payee's.
  final numbers = <PayeeIdentifier>{};

  /// The category most of them were set to; null when none was, or when
  /// two tie.
  int? get mostChosen {
    int? best;
    var most = 0;
    var tied = false;
    for (final MapEntry(key: category, value: count) in votes.entries) {
      if (count > most) {
        best = category;
        most = count;
        tied = false;
      } else if (count == most) {
        tied = true;
      }
    }
    return tied ? null : best;
  }
}

final categorySuggestionsRepositoryProvider =
    Provider<CategorySuggestionsRepository>(
      (ref) =>
          DriftCategorySuggestionsRepository(ref.watch(appDatabaseProvider)),
    );
