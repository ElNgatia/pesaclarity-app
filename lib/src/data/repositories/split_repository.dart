import 'dart:convert';

import 'package:drift/drift.dart';

import '../../domain/plan/plan_inputs.dart';
import '../../domain/split/split_payment.dart';
import '../../domain/time/calendar.dart';
import '../database/app_database.dart';

/// Split payments, their remembered rules by payee, and Plan bills' parts.
class SplitRepository {
  SplitRepository(this._db);

  final AppDatabase _db;

  /// The parts of every split payment among [ids], or of every one when not
  /// given, by transaction id, in order.
  Future<Map<int, List<TransactionPart>>> partsOf([Set<int>? ids]) async {
    final query = _db.select(_db.transactionParts)
      ..orderBy([(p) => OrderingTerm(expression: p.position)]);
    if (ids != null) query.where((p) => p.transactionId.isIn(ids));
    final out = <int, List<TransactionPart>>{};
    for (final row in await query.get()) {
      (out[row.transactionId] ??= []).add(_part(row));
    }
    return out;
  }

  /// The parts of transaction [id], updating as they change; empty when it
  /// is not split.
  Stream<List<TransactionPart>> watchParts(int id) =>
      (_db.select(_db.transactionParts)
            ..where((p) => p.transactionId.equals(id))
            ..orderBy([(p) => OrderingTerm(expression: p.position)]))
          .watch()
          .map((rows) => [for (final r in rows) _part(r)]);

  /// Splits transaction [id] into [parts], replacing any split it had.
  /// Throws [ArgumentError] when they do not add up to its amount.
  Future<void> saveSplit(int id, List<TransactionPart> parts) =>
      _db.transaction(() async {
        final row = await (_db.select(
          _db.transactions,
        )..where((t) => t.id.equals(id))).getSingle();
        final problem = checkSplit(row.amountMinor, parts);
        if (problem != null) {
          throw ArgumentError.value(parts, 'parts', '$problem');
        }
        await _clear(id);
        for (var i = 0; i < parts.length; i++) {
          await _db
              .into(_db.transactionParts)
              .insert(
                TransactionPartsCompanion.insert(
                  transactionId: id,
                  position: i,
                  amountMinor: parts[i].amountMinor,
                  categoryId: Value(parts[i].categoryId),
                  note: Value(parts[i].note),
                  spaceId: Value(parts[i].spaceId),
                ),
              );
        }
        await _touch(id);
      });

  /// Undoes transaction [id]'s split: it counts whole again, in its own
  /// category.
  Future<void> undoSplit(int id) => _db.transaction(() async {
    await _clear(id);
    await _touch(id);
  });

  Future<void> _clear(int id) async {
    await (_db.delete(
      _db.transactionParts,
    )..where((p) => p.transactionId.equals(id))).go();
    await (_db.delete(
      _db.appSettings,
    )..where((s) => s.key.equals(_askKey(id)))).go();
  }

  // Totals follow the transactions table, so a split touches its row.
  Future<void> _touch(int id) => _db.customUpdate(
    'UPDATE transactions SET id = id WHERE id = ?',
    variables: [Variable(id)],
    updates: {_db.transactions},
  );

  /// The split remembered for [payeeId], if any.
  Future<SplitRule?> ruleFor(int payeeId) async {
    final row = await (_db.select(
      _db.splitRules,
    )..where((r) => r.payeeId.equals(payeeId))).getSingleOrNull();
    if (row == null) return null;
    return SplitRule.fromJson(
      (jsonDecode(row.rule) as Map).cast<String, Object?>(),
      askIfOff: row.askIfOff,
    );
  }

  /// Remembers [rule] for [payeeId]: later payments to it split themselves.
  Future<void> remember(int payeeId, SplitRule rule) => _db
      .into(_db.splitRules)
      .insertOnConflictUpdate(
        SplitRulesCompanion.insert(
          payeeId: Value(payeeId),
          rule: jsonEncode(rule.toJson()),
          askIfOff: Value(rule.askIfOff),
        ),
      );

  /// Forgets the split remembered for [payeeId].
  Future<void> forget(int payeeId) => (_db.delete(
    _db.splitRules,
  )..where((r) => r.payeeId.equals(payeeId))).go();

  /// Splits the new money out in [ids] by its payee's remembered split.
  /// One whose split looks off, when the rule asks, is left whole and
  /// listed to ask about instead (see [asks]). Returns how many it split.
  Future<int> applyRules(Iterable<int> ids) async {
    final list = ids.toList();
    if (list.isEmpty) return 0;
    final rules = {
      for (final r in await _db.select(_db.splitRules).get()) r.payeeId: r,
    };
    if (rules.isEmpty) return 0;
    final rows = await (_db.select(
      _db.transactions,
    )..where((t) => t.id.isIn(list) & t.payeeId.isIn(rules.keys))).get();
    var split = 0;
    for (final t in rows) {
      if (t.direction != TransactionDirection.outflow) continue;
      if ((await partsOf({t.id})).isNotEmpty) continue;
      final rule = (await ruleFor(t.payeeId!))!;
      final off = rule.looksOff(
        t.amountMinor,
        restAverageMinor: await _restAverage(t.payeeId!, rule),
      );
      final parts = rule.apply(t.amountMinor);
      if ((off && rule.askIfOff) || parts == null) {
        await _db
            .into(_db.appSettings)
            .insertOnConflictUpdate(
              AppSettingsCompanion.insert(
                key: _askKey(t.id),
                value: '${t.payeeId}',
              ),
            );
        continue;
      }
      await saveSplit(t.id, parts);
      split++;
    }
    return split;
  }

  /// What the rest part of [payeeId]'s last 3 split payments came to on
  /// average; null before there are any.
  Future<int?> _restAverage(int payeeId, SplitRule rule) async {
    final rest = rule.parts.indexWhere((p) => p.mode == SplitRuleMode.rest);
    if (rest < 0) return null;
    final rows = await _db
        .customSelect(
          'SELECT p.amount_minor FROM transaction_parts p '
          'JOIN transactions t ON t.id = p.transaction_id '
          'WHERE t.payee_id = ? AND p.position = ? '
          'ORDER BY t.occurred_at DESC LIMIT 3',
          variables: [Variable(payeeId), Variable(rest)],
          readsFrom: {_db.transactionParts, _db.transactions},
        )
        .get();
    if (rows.isEmpty) return null;
    final sum = rows.fold(0, (s, r) => s + (r.data['amount_minor']! as int));
    return sum ~/ rows.length;
  }

  /// Payments whose remembered split looked off, waiting for the person.
  Stream<List<SplitAsk>> watchAsks() =>
      (_db.select(
        _db.appSettings,
      )..where((s) => s.key.like('$_askPrefix%'))).watch().map(
        (rows) => [
          for (final r in rows)
            (
              transactionId: int.parse(r.key.substring(_askPrefix.length)),
              payeeId: int.parse(r.value),
            ),
        ],
      );

  /// Leaves [id] whole without asking again.
  Future<void> dismissAsk(int id) => (_db.delete(
    _db.appSettings,
  )..where((s) => s.key.equals(_askKey(id)))).go();

  /// The parts of the bills in [recurringIds], by bill id, as [month]
  /// plans them: an "about" part at its average over the 3 months before
  /// (see [aboutAmount]) of what split payments put in its category.
  Future<Map<int, List<BillPart>>> billParts(
    Iterable<int> recurringIds, {
    YearMonth? month,
  }) async {
    final ids = recurringIds.toList();
    if (ids.isEmpty) return const {};
    final rows =
        await (_db.select(_db.billParts)
              ..where((p) => p.recurringId.isIn(ids))
              ..orderBy([(p) => OrderingTerm(expression: p.position)]))
            .get();
    final out = <int, List<BillPart>>{};
    for (final row in rows) {
      var amount = row.amountMinor;
      if (row.isAbout && month != null && row.categoryId != null) {
        amount = aboutAmount(
          await _recentPartTotals(row.categoryId!, month),
          row.amountMinor,
        );
      }
      (out[row.recurringId] ??= []).add(
        BillPart(
          name: row.name,
          categoryId: row.categoryId,
          amountMinor: amount,
          isAbout: row.isAbout,
        ),
      );
    }
    return out;
  }

  /// What split payments put in [categoryId] in each of the 3 months
  /// before [month] that had any, oldest first.
  Future<List<int>> _recentPartTotals(int categoryId, YearMonth month) async {
    final totals = <int>[];
    for (var m = month.previous.previous.previous; m != month; m = m.next) {
      final row = await _db
          .customSelect(
            'SELECT SUM(p.amount_minor) AS total FROM transaction_parts p '
            'JOIN transactions t ON t.id = p.transaction_id '
            'WHERE p.category_id = ? AND t.occurred_at >= ? '
            'AND t.occurred_at < ?',
            variables: [
              Variable(categoryId),
              Variable(m.startInstant),
              Variable(m.endInstant),
            ],
            readsFrom: {_db.transactionParts, _db.transactions},
          )
          .getSingle();
      if (row.data['total'] case final int total) totals.add(total);
    }
    return totals;
  }

  /// Gives bill [recurringId] [parts], replacing any it had; none makes it
  /// one amount again.
  Future<void> saveBillParts(int recurringId, List<BillPart> parts) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.billParts,
        )..where((p) => p.recurringId.equals(recurringId))).go();
        for (var i = 0; i < parts.length; i++) {
          await _db
              .into(_db.billParts)
              .insert(
                BillPartsCompanion.insert(
                  recurringId: recurringId,
                  position: i,
                  name: parts[i].name,
                  categoryId: Value(parts[i].categoryId),
                  amountMinor: parts[i].amountMinor,
                  isAbout: Value(parts[i].isAbout),
                ),
              );
        }
      });

  static const _askPrefix = 'split.ask.';
  static String _askKey(int id) => '$_askPrefix$id';

  static TransactionPart _part(TransactionPartRow row) => TransactionPart(
    amountMinor: row.amountMinor,
    categoryId: row.categoryId,
    note: row.note,
    spaceId: row.spaceId,
  );
}
