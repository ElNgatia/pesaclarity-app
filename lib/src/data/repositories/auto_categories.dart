import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// The transactions in [db] with no category of the person's own, each with
/// its payee: of [transactionIds] or of [payeeId] when given.
Future<List<(TransactionRecord, Payee?)>> uncategorisedWithPayees(
  AppDatabase db, {
  Iterable<int>? transactionIds,
  int? payeeId,
}) async {
  final t = db.transactions;
  final p = db.payees;
  final query = db.select(t).join([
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
  return [
    for (final row in await query.get())
      (row.readTable(t), row.readTableOrNull(p)),
  ];
}

/// Sets the category suggested for transaction [id] in [db], or clears it
/// with nulls.
Future<void> setAutoCategory(
  AppDatabase db,
  int id, {
  required int? categoryId,
  required SuggestionSource? source,
  required double? confidence,
}) => (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
  TransactionsCompanion(
    autoCategoryId: Value(categoryId),
    autoCategorySource: Value(source),
    autoCategoryConfidence: Value(confidence),
  ),
);

/// The id of the newest transaction in [db], or null when there is none.
Future<int?> newestTransactionId(AppDatabase db) {
  final newest = db.transactions.id.max();
  return (db.selectOnly(
    db.transactions,
  )..addColumns([newest])).map((row) => row.read(newest)).getSingle();
}
