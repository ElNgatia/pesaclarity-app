import 'package:drift/drift.dart';

import '../../domain/accounts/mpesa_lines.dart' show mpesaInstitutionId;
import '../../domain/ledger/fuliza_terms.dart';
import '../../domain/ledger/message_identity.dart';
import '../database/app_database.dart';

/// Puts back as two transactions a payment Fuliza paid for in full and
/// Fuliza's notice for it. The two print one code, amount and minute, so
/// earlier versions took them for one: from messages the second was merged
/// into the first, and from a statement the second line was dropped. Only
/// the message's text was never kept, so each side comes back from what the
/// one kept still holds:
///
/// * a payment that took in the notice keeps what the notice brought (what
///   Fuliza is owed, its due date and, when the payment printed no cost of
///   its own, the access fee): the draw is written again from them, with
///   Fuliza's access fee. The payment's balance tells whether the cost was
///   its own: with Fuliza paying it all, only a cost of its own came out of
///   the wallet. Without balances to tell, a payment to a till, which costs
///   the payer nothing, gave its cost back;
/// * a Fuliza draw that took in the payment keeps the payment's balance and
///   name: the payment is written again with them, of no kind and with no
///   cost, which its message alone knows;
/// * a Fuliza line from a statement with no payment of its code: the
///   payment is written again with its amount and time, of no kind, with no
///   other party, unless the journal shows the person removed a transaction
///   on that account at that time.
///
/// A payment written back takes the message the draw kept, its own (a
/// bank's confirmation of it comes after M-Pesa's; in the other order,
/// reading again gives it the bank's reading of the same payment). A draw
/// written back takes none: the message the payment kept may be the
/// notice's or a bank's confirmation of the same payment (KCB's for its
/// paybill prints the same code), and nothing stored tells which. The
/// payment lets go of it, so reading the messages again, by their codes,
/// takes a bank's confirmation back to the payment, and leaves the draw as
/// it is written.
///
/// Returns how many sides it wrote again. Run once per space (see
/// `repairBalancesOnce`): a payment the person removes afterwards stays
/// removed.
Future<int> splitFulizaNotices(AppDatabase db) async {
  final t = db.transactions;
  final wallets = {
    for (final a in await (db.select(
      db.accounts,
    )..where((a) => a.institutionId.equals(mpesaInstitutionId))).get())
      a.id,
  };
  if (wallets.isEmpty) return 0;
  final rows =
      await (db.select(t)..where(
            (t) =>
                t.accountId.isIn(wallets) &
                t.receiptNo.isNotNull() &
                t.source.isInValues(const [
                  TransactionSource.sms,
                  TransactionSource.statement,
                ]),
          ))
          .get();
  final hashes = {for (final r in rows) ?r.messageHash};
  String code(String receipt) => receipt.trim().toUpperCase();
  final paymentCodes = {
    for (final r in rows)
      if (r.direction == TransactionDirection.outflow)
        (r.accountId, code(r.receiptNo!)),
  };
  bool isFuliza(TransactionKind? kind) =>
      kind == TransactionKind.fulizaDraw ||
      kind == TransactionKind.fulizaRepayment;
  var written = 0;
  for (final r in rows) {
    final twin = r.twinMessageHash;
    final key = r.dedupeKey;
    if (r.source == TransactionSource.sms &&
        twin != null &&
        !hashes.contains(twin)) {
      if (r.direction == TransactionDirection.outflow &&
          !isFuliza(r.kind) &&
          r.owedAfterMinor != null) {
        // Only Fuliza's notice prints what is owed on M-Pesa: the payment
        // took it in.
        final fee = fulizaTerms.accessFee(r.amountMinor);
        // The payment's cost is the notice's access fee unless it was the
        // payment's own.
        final feeFromNotice =
            r.feeMinor == fee &&
            !(await _walletPaidOwnCost(db, r) ??
                r.kind != TransactionKind.till);
        await db
            .into(t)
            .insert(
              TransactionsCompanion.insert(
                accountId: r.accountId,
                occurredAt: r.occurredAt,
                amountMinor: r.amountMinor,
                currency: Value(r.currency),
                direction: TransactionDirection.inflow,
                kind: const Value(TransactionKind.fulizaDraw),
                feeMinor: Value(fee),
                receiptNo: Value(r.receiptNo),
                source: TransactionSource.sms,
                dedupeKey: Value(
                  key == null
                      ? null
                      : keyOfItsOwn(
                          key,
                          TransactionDirection.inflow,
                          TransactionKind.fulizaDraw,
                        ),
                ),
                owedAfterMinor: Value(r.owedAfterMinor),
                owedDueAt: Value(r.owedDueAt),
                readBy: Value(r.readBy),
              ),
            );
        await (db.update(t)..where((t) => t.id.equals(r.id))).write(
          TransactionsCompanion(
            // Kept only when the payment printed no cost of its own.
            feeMinor: feeFromNotice ? const Value(0) : const Value.absent(),
            owedAfterMinor: const Value(null),
            owedDueAt: const Value(null),
            twinMessageHash: const Value(null),
          ),
        );
        written++;
        continue;
      }
      if (r.kind == TransactionKind.fulizaDraw &&
          (r.balanceAfterMinor != null || r.counterpartyName != null)) {
        // Fuliza's notice prints no balance and no other party: the
        // payment brought them.
        final minute = DateTime.utc(
          r.occurredAt.year,
          r.occurredAt.month,
          r.occurredAt.day,
          r.occurredAt.hour,
          r.occurredAt.minute,
        );
        await db
            .into(t)
            .insert(
              TransactionsCompanion.insert(
                accountId: r.accountId,
                occurredAt: minute,
                amountMinor: r.amountMinor,
                currency: Value(r.currency),
                direction: TransactionDirection.outflow,
                receiptNo: Value(r.receiptNo),
                source: TransactionSource.sms,
                // The payment's own message: a bank confirms a payment after
                // M-Pesa's message for it, so the draw took M-Pesa's first.
                messageHash: Value(twin),
                dedupeKey: Value(
                  key == null
                      ? null
                      : keyOfItsOwn(key, TransactionDirection.outflow, null),
                ),
                balanceAfterMinor: Value(r.balanceAfterMinor),
                counterpartyName: Value(r.counterpartyName),
              ),
            );
        await (db.update(t)..where((t) => t.id.equals(r.id))).write(
          const TransactionsCompanion(
            balanceAfterMinor: Value(null),
            counterpartyName: Value(null),
            twinMessageHash: Value(null),
          ),
        );
        written++;
        continue;
      }
    }
    if (r.source == TransactionSource.statement &&
        r.kind == TransactionKind.fulizaDraw &&
        !paymentCodes.contains((r.accountId, code(r.receiptNo!))) &&
        !await _removedAt(db, r)) {
      await db
          .into(t)
          .insert(
            TransactionsCompanion.insert(
              accountId: r.accountId,
              occurredAt: r.occurredAt,
              amountMinor: r.amountMinor,
              currency: Value(r.currency),
              direction: TransactionDirection.outflow,
              receiptNo: Value(r.receiptNo),
              source: TransactionSource.statement,
              dedupeKey: Value(
                key == null
                    ? null
                    : keyOfItsOwn(key, TransactionDirection.outflow, null),
              ),
            ),
          );
      paymentCodes.add((r.accountId, code(r.receiptNo!)));
      written++;
    }
  }
  return written;
}

/// Whether [payment]'s balance says the wallet paid a cost of its own for
/// it: Fuliza drew all of its amount, so the wallet went from the balance
/// before it down by that cost alone, or stayed where it was. Null when
/// the balances do not tell.
Future<bool?> _walletPaidOwnCost(
  AppDatabase db,
  TransactionRecord payment,
) async {
  final after = payment.balanceAfterMinor;
  if (after == null) return null;
  final t = db.transactions;
  final before =
      await (db.select(t)
            ..where(
              (t) =>
                  t.accountId.equals(payment.accountId) &
                  t.id.equals(payment.id).not() &
                  t.balanceAfterMinor.isNotNull() &
                  (t.occurredAt.isSmallerThanValue(payment.occurredAt) |
                      (t.occurredAt.equals(payment.occurredAt) &
                          t.id.isSmallerThanValue(payment.id))),
            )
            ..orderBy([
              (t) => OrderingTerm.desc(t.occurredAt),
              (t) => OrderingTerm.desc(t.id),
            ])
            ..limit(1))
          .getSingleOrNull();
  final paid = before == null ? null : before.balanceAfterMinor! - after;
  return switch (paid) {
    0 => false,
    final p? when p == payment.feeMinor => true,
    _ => null,
  };
}

/// Whether the journal shows a transaction on [line]'s account, in its
/// minute, that is no longer stored: one the person removed, such as the
/// payment a Fuliza line was for.
Future<bool> _removedAt(AppDatabase db, TransactionRecord line) async {
  final at = line.occurredAt.toUtc();
  final minute = DateTime.utc(at.year, at.month, at.day, at.hour, at.minute);
  final removed = await db
      .customSelect(
        'SELECT 1 FROM journal_entries j '
        "WHERE j.source_kind = 'transaction' AND j.account_id = ? "
        'AND j.occurred_at >= ? AND j.occurred_at < ? '
        'AND NOT EXISTS (SELECT 1 FROM transactions t WHERE t.id = j.source_id) '
        'LIMIT 1',
        variables: [
          Variable.withInt(line.accountId),
          Variable.withDateTime(minute),
          Variable.withDateTime(minute.add(const Duration(minutes: 1))),
        ],
        readsFrom: {db.journalEntries, db.transactions},
      )
      .get();
  return removed.isNotEmpty;
}
