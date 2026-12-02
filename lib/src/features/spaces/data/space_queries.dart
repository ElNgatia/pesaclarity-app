import 'package:drift/drift.dart';

import '../../../data/database/app_database.dart';
import '../../../data/repositories/message_reads_repository.dart';
import '../../../data/repositories/savings_links.dart';
import '../../../domain/accounts/mpesa_family.dart';
import '../../../domain/accounts/mpesa_lines.dart';

/// Payments in [db] since [since] on accounts of the [institutions], on the
/// M-Pesa [lines] and, with [withPochi], on the owner's Pochi, that are not
/// own transfers. Newest first.
Future<List<(TransactionRecord, Account)>> recentOnSharedLines(
  AppDatabase db, {
  required Iterable<String> institutions,
  required List<String> lines,
  required bool withPochi,
  required DateTime since,
}) async {
  final t = db.transactions;
  final a = db.accounts;
  final shared =
      a.institutionId.isIn(institutions) |
      (a.institutionId.equals(mpesaInstitutionId) & a.reference.isIn(lines)) |
      (a.institutionId.equals(mpesaInstitutionId) &
          a.reference.equals(pochiReference) &
          Constant(withPochi));
  final rows =
      await (db.select(t).join([innerJoin(a, a.id.equalsExp(t.accountId))])
            ..where(
              shared &
                  t.occurredAt.isBiggerOrEqualValue(since) &
                  t.transferPairId.isNull(),
            )
            ..orderBy([OrderingTerm.desc(t.occurredAt)]))
          .get();
  return [for (final row in rows) (row.readTable(t), row.readTable(a))];
}

/// Payments out of [db] since [since] that nothing has sorted yet: no link,
/// transfer, category or payee, and not on a space's own accounts. Newest
/// first.
Future<List<(TransactionRecord, Account)>> recentUnsortedOutflows(
  AppDatabase db, {
  required DateTime since,
}) async {
  final t = db.transactions;
  final a = db.accounts;
  final rows =
      await (db.select(t).join([innerJoin(a, a.id.equalsExp(t.accountId))])
            ..where(
              t.occurredAt.isBiggerOrEqualValue(since) &
                  t.direction.equalsValue(TransactionDirection.outflow) &
                  t.linkId.isNull() &
                  t.transferPairId.isNull() &
                  t.transferAccountId.isNull() &
                  t.categoryOverrideId.isNull() &
                  t.autoCategoryId.isNull() &
                  t.payeeId.isNull() &
                  a.type.isNotInValues([
                    AccountType.heldForSpace,
                    AccountType.ownersAccount,
                    AccountType.paidBySpace,
                  ]),
            )
            ..orderBy([OrderingTerm.desc(t.occurredAt)]))
          .get();
  return [for (final row in rows) (row.readTable(t), row.readTable(a))];
}

/// Turns the foreign key checks of [db] on or off.
Future<void> setForeignKeys(AppDatabase db, {required bool on}) =>
    db.customStatement('PRAGMA foreign_keys = ${on ? 'ON' : 'OFF'}');

/// Removes what happened from [from] up to [to] in [db]. Rows that point
/// at what goes let go of it, as the database's own rules say.
Future<void> clearSpaceRange(AppDatabase db, DateTime from, DateTime to) =>
    db.transaction(() async {
      final ids = [
        for (final t
            in await (db.select(db.transactions)..where(
                  (t) =>
                      t.occurredAt.isBiggerOrEqualValue(from) &
                      t.occurredAt.isSmallerThanValue(to),
                ))
                .get())
          t.id,
      ];
      if (ids.isNotEmpty) {
        await setAsideMessagesOf(db, ids);
        await (db.update(db.transactions)
              ..where((t) => t.transferPairId.isIn(ids)))
            .write(const TransactionsCompanion(transferPairId: Value(null)));
        await (db.delete(db.transactions)..where((t) => t.id.isIn(ids))).go();
      }
      await (db.delete(db.sales)..where(
            (s) =>
                s.soldAt.isBiggerOrEqualValue(from) &
                s.soldAt.isSmallerThanValue(to),
          ))
          .go();
      await (db.delete(db.quickRecords)..where(
            (q) =>
                q.at.isBiggerOrEqualValue(from) & q.at.isSmallerThanValue(to),
          ))
          .go();
      await clearSavingsRange(db, from, to);
      // What was deleted by hand in the range goes from Recently deleted.
      await (db.delete(db.deletedTransactions)..where(
            (d) =>
                d.occurredAt.isBiggerOrEqualValue(from) &
                d.occurredAt.isSmallerThanValue(to),
          ))
          .go();
    });
