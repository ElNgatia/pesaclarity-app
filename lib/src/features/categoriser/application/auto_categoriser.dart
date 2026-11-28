import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../domain/categoriser/categoriser.dart';
import '../../../domain/categoriser/suggester.dart';
import '../../../domain/ledger/ledger_entry.dart';

/// Predicts categories for transactions and writes confident predictions to
/// the local database as intelligent storage for on-device learning & federated ML.
class AutoCategoriser {
  AutoCategoriser(this._db);

  final AppDatabase _db;

  /// Runs predictions on eligible transactions using [suggester].
  ///
  /// Can be constrained to specific [transactionIds] or a specific [payeeId].
  /// Processes transactions in batches of 200 within atomic transactions.
  ///
  /// The model stays open for the whole run even if it is reloaded
  /// meanwhile; one already replaced categorises nothing (0), and its
  /// replacement takes the next run.
  ///
  /// A similar payee the person sorted by hand sets the category of new
  /// transactions only, those no whole run has seen yet. For the rest it
  /// changes nothing: sorting one payee never re-sorts what is already in
  /// the ledger, and a category it gave earlier stays until the person's
  /// own choice for the payee replaces it.
  Future<int> autoCategorise(
    CategorySuggester suggester, {
    Iterable<int>? transactionIds,
    int? payeeId,
  }) async {
    final categoriser = suggester.categoriser;
    if (categoriser is SharedCategoriser) {
      return await categoriser.borrow(
            () => _autoCategorise(
              suggester,
              transactionIds: transactionIds,
              payeeId: payeeId,
            ),
          ) ??
          0;
    }
    return _autoCategorise(
      suggester,
      transactionIds: transactionIds,
      payeeId: payeeId,
    );
  }

  Future<int> _autoCategorise(
    CategorySuggester suggester, {
    Iterable<int>? transactionIds,
    int? payeeId,
  }) async {
    final t = _db.transactions;
    final p = _db.payees;

    final query = _db.select(t).join([
      leftOuterJoin(p, p.id.equalsExp(t.payeeId)),
    ]);

    final conditions = <Expression<bool>>[t.categoryOverrideId.isNull()];

    if (transactionIds != null) {
      conditions.add(t.id.isIn(transactionIds));
    }
    if (payeeId != null) {
      conditions.add(t.payeeId.equals(payeeId));
    }

    query.where(conditions.reduce((a, b) => a & b));

    // Read before the rows, so every transaction up to it is in them or
    // has a category of its own.
    final seenUpTo = await _seenUpTo();
    final newest = await _newestId();
    final rows = await query.get();
    var changed = 0;
    const batchSize = 200;

    for (var i = 0; i < rows.length; i += batchSize) {
      final batch = rows.skip(i).take(batchSize).toList();
      await _db.transaction(() async {
        for (final row in batch) {
          final tx = row.readTable(t);
          final payee = row.readTableOrNull(p);

          // The payee's category applies, or money from them asks what it
          // was: either way no suggestion is kept.
          final asksPurpose =
              (payee?.askPurpose ?? false) &&
              tx.direction == TransactionDirection.inflow;
          if (payee?.defaultCategoryId != null || asksPurpose) {
            if (tx.autoCategoryId != null ||
                tx.autoCategorySource != null ||
                tx.autoCategoryConfidence != null) {
              await (_db.update(
                _db.transactions,
              )..where((tbl) => tbl.id.equals(tx.id))).write(
                const TransactionsCompanion(
                  autoCategoryId: Value(null),
                  autoCategorySource: Value(null),
                  autoCategoryConfidence: Value(null),
                ),
              );
              changed++;
            }
            continue;
          }

          final entry = LedgerEntry(
            id: tx.id,
            accountId: tx.accountId,
            occurredAt: tx.occurredAt,
            amountMinor: tx.amountMinor,
            direction: tx.direction,
            kind: tx.kind ?? TransactionKind.bank,
            currency: tx.currency,
            feeMinor: tx.feeMinor,
            payeeId: tx.payeeId,
            payeeName: payee?.displayName,
            counterpartyName: tx.counterpartyName,
            counterpartyKind: tx.counterpartyKind,
            counterpartyValue: tx.counterpartyValue,
            note: tx.item,
          );

          // Without a mark this is the first run since similar payees
          // came: everything here was in the ledger before them.
          final isNew = seenUpTo != null && tx.id > seenUpTo;
          final suggestion = suggester.suggest(entry, similar: isNew);
          if (!isNew &&
              tx.autoCategoryId != null &&
              tx.autoCategorySource == SuggestionSource.similarPayee &&
              suggestion?.source != SuggestionSource.correction) {
            continue;
          }
          final int? newAutoId;
          final SuggestionSource? newSource;
          final double? newConfidence;

          if (autoApplies(suggestion)) {
            newAutoId = suggestion!.categoryId;
            newSource = suggestion.source;
            newConfidence = suggestion.confidence;
          } else {
            newAutoId = null;
            newSource = null;
            newConfidence = null;
          }

          if (tx.autoCategoryId != newAutoId ||
              tx.autoCategorySource != newSource ||
              tx.autoCategoryConfidence != newConfidence) {
            await (_db.update(
              _db.transactions,
            )..where((tbl) => tbl.id.equals(tx.id))).write(
              TransactionsCompanion(
                autoCategoryId: Value(newAutoId),
                autoCategorySource: Value(newSource),
                autoCategoryConfidence: Value(newConfidence),
              ),
            );
            changed++;
          }
        }
      });
    }

    // Only a whole run has seen every transaction up to the newest.
    if (transactionIds == null && payeeId == null && newest != null) {
      await _markSeen(newest);
    }
    return changed;
  }

  /// Where the open space keeps the newest transaction a whole run has
  /// been through. Later ones are new: a similar payee can sort them.
  static const seenUpToKey = 'categoriser.seenUpTo';

  Future<int?> _seenUpTo() async {
    final id = (await DriftAppSettingsRepository(_db)
        .readJson(seenUpToKey))?['id'];
    return id is int ? id : null;
  }

  Future<int?> _newestId() {
    final newest = _db.transactions.id.max();
    return (_db.selectOnly(
      _db.transactions,
    )..addColumns([newest])).map((row) => row.read(newest)).getSingle();
  }

  /// Moves the mark up to [id], never back: runs can overlap.
  Future<void> _markSeen(int id) => _db.transaction(() async {
    final seen = await _seenUpTo();
    if (seen != null && seen >= id) return;
    await DriftAppSettingsRepository(_db).writeJson(seenUpToKey, {'id': id});
  });
}

final autoCategoriserProvider = Provider<AutoCategoriser>(
  (ref) => AutoCategoriser(ref.watch(appDatabaseProvider)),
);
