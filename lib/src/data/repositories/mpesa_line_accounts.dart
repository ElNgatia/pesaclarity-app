import 'package:drift/drift.dart';

import '../../domain/accounts/mpesa_family.dart';
import '../../domain/accounts/mpesa_lines.dart';
import '../database/app_database.dart';

/// The M-Pesa accounts in [db] that line [lineId] is read into.
Future<List<Account>> mpesaLineAccounts(AppDatabase db, String lineId) =>
    _lineAccounts(db, lineId).get();

/// The M-Pesa account in [db] that line [lineId] is read into, or null.
Future<Account?> mpesaLineAccount(AppDatabase db, String lineId) =>
    _lineAccounts(db, lineId).getSingleOrNull();

SimpleSelectStatement<$AccountsTable, Account> _lineAccounts(
  AppDatabase db,
  String lineId,
) => db.select(db.accounts)
  ..where(
    (a) =>
        a.institutionId.equals(mpesaInstitutionId) &
        a.reference.equals(lineReference(lineId)),
  );

/// The ids of the transactions in [db] on any of [accountIds], oldest
/// first.
Future<List<int>> transactionIdsOn(
  AppDatabase db,
  List<int> accountIds,
) async => [
  for (final t
      in await (db.select(db.transactions)
            ..where((t) => t.accountId.isIn(accountIds))
            ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
          .get())
    t.id,
];

/// Makes account [accountId] in [db] the one line [lineId] is read into.
Future<void> setLineOfAccount(AppDatabase db, int accountId, String lineId) =>
    (db.update(db.accounts)..where((a) => a.id.equals(accountId))).write(
      AccountsCompanion(reference: Value(lineReference(lineId))),
    );

/// Makes the M-Pesa accounts in [db] that are of no line yet line
/// [lineId]'s.
Future<void> setLineOfUnsplitMpesa(AppDatabase db, String lineId) =>
    (db.update(db.accounts)..where(
          (a) =>
              a.institutionId.equals(mpesaInstitutionId) & a.reference.isNull(),
        ))
        .write(AccountsCompanion(reference: Value(lineReference(lineId))));

/// The transactions in [db] on M-Pesa accounts other than Pochi la
/// Biashara, oldest first.
Future<List<TransactionRecord>> storedMpesaTransactions(AppDatabase db) async {
  final t = db.transactions;
  final a = db.accounts;
  final rows =
      await (db.select(t).join([innerJoin(a, a.id.equalsExp(t.accountId))])
            ..where(
              a.institutionId.equals(mpesaInstitutionId) &
                  (a.reference.isNull() |
                      a.reference.equals(pochiReference).not()),
            )
            ..orderBy([OrderingTerm.asc(t.occurredAt)]))
          .get();
  return [for (final row in rows) row.readTable(t)];
}
