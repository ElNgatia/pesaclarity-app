import 'package:drift/drift.dart';

import '../database/app_database.dart';

/// Writes one transaction typed in by hand to [db] and returns its id. A
/// null [currency] keeps the column's default.
Future<int> addManualRecord(
  AppDatabase db, {
  required int accountId,
  required DateTime occurredAt,
  required int amountMinor,
  required TransactionDirection direction,
  String? currency,
  String? counterpartyName,
  String? item,
  int? categoryId,
  String? linkId,
  String? linkedSpaceId,
}) => db
    .into(db.transactions)
    .insert(
      TransactionsCompanion.insert(
        accountId: accountId,
        occurredAt: occurredAt,
        amountMinor: amountMinor,
        direction: direction,
        currency: Value.absentIfNull(currency),
        source: TransactionSource.manual,
        counterpartyName: Value.absentIfNull(counterpartyName),
        item: Value.absentIfNull(item),
        categoryOverrideId: Value.absentIfNull(categoryId),
        linkId: Value.absentIfNull(linkId),
        linkedSpaceId: Value.absentIfNull(linkedSpaceId),
      ),
    );

/// Files transaction [id] in [db] under [categoryId].
Future<void> setCategoryOverride(AppDatabase db, int id, int? categoryId) =>
    (db.update(db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(categoryOverrideId: Value(categoryId)),
    );
