import 'package:drift/drift.dart';

import '../../../data/database/app_database.dart';

/// [row] as a statement import adds it: marked as from a statement, and at
/// [occurredAt] when given.
TransactionsCompanion statementRow(
  TransactionsCompanion row, {
  DateTime? occurredAt,
}) {
  final fromStatement = row.copyWith(
    source: const Value(TransactionSource.statement),
  );
  return occurredAt == null
      ? fromStatement
      : fromStatement.copyWith(occurredAt: Value(occurredAt));
}

/// The record of one statement import.
ImportsCompanion statementImportRecord({
  required int accountId,
  required String fileHash,
  required DateTime periodStart,
  required DateTime periodEnd,
  required DateTime importedAt,
  required int closingBalanceMinor,
  required int reconciliationGapMinor,
  required String? institutionId,
  required int openingBalanceMinor,
  required int transactionCount,
  required int addedCount,
  required int duplicateCount,
  required int unreadCount,
  required StatementImportResult result,
}) => ImportsCompanion.insert(
  accountId: accountId,
  fileHash: fileHash,
  periodStart: periodStart,
  periodEnd: periodEnd,
  importedAt: importedAt,
  closingBalanceMinor: Value(closingBalanceMinor),
  reconciliationGapMinor: Value(reconciliationGapMinor),
  institutionId: Value(institutionId),
  openingBalanceMinor: Value(openingBalanceMinor),
  transactionCount: Value(transactionCount),
  addedCount: Value(addedCount),
  duplicateCount: Value(duplicateCount),
  unreadCount: Value(unreadCount),
  result: Value(result),
);
