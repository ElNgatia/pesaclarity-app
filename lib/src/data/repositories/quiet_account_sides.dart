import 'package:drift/drift.dart';

import '../../domain/ledger/own_transfers.dart' show waitingTransferWindow;
import '../database/app_database.dart';

// Money the person says moved to or from another account of theirs pairs
// with that account's own message when it comes. An account added by hand,
// such as cash, gets no messages, so its side is written at once, as it is
// for the savings apps the app keeps (decision 0028): the money leaves one
// account and arrives on the other, an own transfer.

/// The dedupe key of the side written for transaction [id] on an account
/// that gets no messages (see [writeQuietSide]).
String quietSideKey(int id) => '$_quietSide$id';

const _quietSide = 'own-side:';

/// Whether a row with [dedupeKey] is a side [writeQuietSide] wrote: it
/// follows its payment, so the person changes that instead.
bool isQuietSide(String? dedupeKey) =>
    dedupeKey?.startsWith(_quietSide) ?? false;

/// Whether no message or statement ever tells about [account]: cash or
/// another account added by hand, that the app does not keep in step itself
/// as it does a savings app, a SACCO, a member of the M-Pesa family or
/// money between spaces.
Future<bool> getsNoMessages(AppDatabase db, Account account) async =>
    const {AccountType.cash, AccountType.other}.contains(account.type) &&
    account.institutionId == null &&
    account.product == null &&
    account.familyOf == null &&
    account.linkedSpaceId == null &&
    !account.type.isBetweenSpaces &&
    await (db.select(db.saccoDetails)
              ..where((s) => s.accountId.equals(account.id))
              ..limit(1))
            .getSingleOrNull() ==
        null;

/// Brings the side of transaction [id] on an account that gets no messages
/// in step with where the person said its money went or came from: written
/// at once and paired with it, moved when they name another account, and
/// removed when they clear it. Money the person already typed on that
/// account for it, unpaired, the same amount the other way within
/// [waitingTransferWindow], pairs with it instead, as pairing would have.
/// Returns whether [id] now has such a side.
Future<bool> writeQuietSide(AppDatabase db, int id) async {
  final t = db.transactions;
  final row = await (db.select(
    t,
  )..where((t) => t.id.equals(id))).getSingleOrNull();
  if (row == null) return false;
  final key = quietSideKey(id);
  final side =
      await (db.select(t)..where(
            (t) =>
                t.accountId.isNotValue(row.accountId) & t.dedupeKey.equals(key),
          ))
          .getSingleOrNull();
  final targetId = row.transferAccountId;
  final target = targetId == null || targetId == row.accountId
      ? null
      : await (db.select(
          db.accounts,
        )..where((a) => a.id.equals(targetId))).getSingleOrNull();
  final wanted =
      target != null &&
      target.currency == row.currency &&
      await getsNoMessages(db, target);
  if (side != null && (!wanted || side.accountId != target.id)) {
    await (db.update(t)..where((t) => t.transferPairId.equals(side.id))).write(
      const TransactionsCompanion(transferPairId: Value(null)),
    );
    await (db.delete(t)..where((t) => t.id.equals(side.id))).go();
  } else if (side != null) {
    // Run again for it, as the repair does: its side follows what it says.
    await (db.update(t)..where((t) => t.id.equals(side.id))).write(
      TransactionsCompanion(
        occurredAt: Value(row.occurredAt),
        amountMinor: Value(row.amountMinor),
      ),
    );
    return true;
  }
  if (!wanted) return false;
  final pairedElsewhere =
      row.transferPairId != null && row.transferPairId != side?.id;
  if (pairedElsewhere) return false;
  final typed = await _typedFor(db, row, target.id);
  if (typed != null) {
    await (db.update(t)..where((t) => t.id.equals(typed.id))).write(
      TransactionsCompanion(transferPairId: Value(id)),
    );
    await (db.update(t)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(transferPairId: Value(typed.id)),
    );
    return false;
  }
  final mirror = await db
      .into(t)
      .insert(
        TransactionsCompanion.insert(
          accountId: target.id,
          occurredAt: row.occurredAt,
          amountMinor: row.amountMinor,
          currency: Value(row.currency),
          direction: row.direction == TransactionDirection.outflow
              ? TransactionDirection.inflow
              : TransactionDirection.outflow,
          source: TransactionSource.manual,
          dedupeKey: Value(key),
          transferPairId: Value(id),
          transferAccountId: Value(row.accountId),
        ),
      );
  await (db.update(t)..where((t) => t.id.equals(id))).write(
    TransactionsCompanion(transferPairId: Value(mirror)),
  );
  return true;
}

/// Money on [accountId] that [row]'s other side may already be, as the
/// person typed it there: unpaired, the same amount and currency the other
/// way, within [waitingTransferWindow] of it, naming no other account, not
/// a correction or a side written for another payment, and not a pair the
/// person unmatched. The nearest in time.
Future<TransactionRecord?> _typedFor(
  AppDatabase db,
  TransactionRecord row,
  int accountId,
) async {
  final t = db.transactions;
  final candidates =
      await (db.select(t)..where(
            (t) =>
                t.accountId.equals(accountId) &
                t.transferPairId.isNull() &
                t.direction.equalsValue(
                  row.direction == TransactionDirection.outflow
                      ? TransactionDirection.inflow
                      : TransactionDirection.outflow,
                ) &
                t.amountMinor.equals(row.amountMinor) &
                t.currency.equals(row.currency) &
                t.occurredAt.isBetweenValues(
                  row.occurredAt.subtract(waitingTransferWindow),
                  row.occurredAt.add(waitingTransferWindow),
                ) &
                (t.transferAccountId.isNull() |
                    t.transferAccountId.equals(row.accountId)) &
                (t.kind.isNull() |
                    t.kind.equalsValue(TransactionKind.correction).not()) &
                (t.dedupeKey.isNull() | t.dedupeKey.like('own-side:%').not()),
          ))
          .get();
  if (candidates.isEmpty) return null;
  final declined = {
    for (final d
        in await (db.select(db.declinedTransfers)..where(
              (d) => d.outflowId.equals(row.id) | d.inflowId.equals(row.id),
            ))
            .get())
      d.outflowId == row.id ? d.inflowId : d.outflowId,
  };
  Duration gap(TransactionRecord r) =>
      r.occurredAt.difference(row.occurredAt).abs();
  final open = [
    for (final c in candidates)
      if (!declined.contains(c.id)) c,
  ]..sort((a, b) => gap(a).compareTo(gap(b)));
  return open.firstOrNull;
}

/// Removes the side [writeQuietSide] wrote for [id], or the one [id] is,
/// when the person unmatches the two.
Future<void> removeQuietSides(AppDatabase db, Iterable<int> ids) async {
  final keys = [for (final id in ids) quietSideKey(id)];
  if (keys.isEmpty) return;
  await (db.delete(db.transactions)..where(
        (t) =>
            t.dedupeKey.isIn(keys) &
            t.source.equalsValue(TransactionSource.manual),
      ))
      .go();
}

/// Runs [writeQuietSide] over every transaction stored as moved to or from
/// an account that gets no messages and still waiting for its other side,
/// as an earlier version left them. Returns how many got their side.
Future<int> writeStoredQuietSides(AppDatabase db) async {
  final rows =
      await (db.select(db.transactions)..where(
            (t) => t.transferAccountId.isNotNull() & t.transferPairId.isNull(),
          ))
          .get();
  var written = 0;
  for (final row in rows) {
    if (await writeQuietSide(db, row.id)) written++;
  }
  return written;
}
