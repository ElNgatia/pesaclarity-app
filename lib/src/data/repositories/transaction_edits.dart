import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/time/clock.dart';
import '../../domain/ledger/ledger_role.dart';
import '../../domain/ledger/row_origin.dart';
import '../../domain/ledger/transaction_changes.dart';
import '../../domain/spaces/space_categories.dart';
import '../../domain/time/calendar.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import 'loan_links_repository.dart';
import 'quiet_account_sides.dart';
import 'sacco_links.dart';
import 'savings_links.dart';
import 'transactions_repository.dart';

/// A transaction as it was just before Delete, with what pointed at it,
/// so that bringing it back puts back the same row, id, tags and links.
class DeletedTransaction {
  const DeletedTransaction({
    required this.row,
    this.tagIds = const [],
    this.etims = false,
    this.loan,
    this.loanPayments = const [],
    this.debt,
    this.debtInstalments = const [],
    this.paidLoan = const {},
    this.paidDebt = const [],
  });

  /// What [toJson] wrote.
  factory DeletedTransaction.fromJson(Map<String, Object?> json) {
    Map<String, dynamic> map(Object? o) => (o! as Map).cast<String, dynamic>();
    List<Object?> list(Object? o) => (o as List?) ?? const [];
    return DeletedTransaction(
      row: TransactionRecord.fromJson(map(json['row'])),
      tagIds: [for (final t in list(json['tags'])) t! as int],
      etims: json['etims'] == true,
      loan: json['loan'] == null
          ? null
          : LentLoanRecord.fromJson(map(json['loan'])),
      loanPayments: [
        for (final p in list(json['payments']))
          LoanPaymentRecord.fromJson(map(p)),
      ],
      debt: json['debt'] == null
          ? null
          : DebtRecord.fromJson(map(json['debt'])),
      debtInstalments: [
        for (final i in list(json['instalments']))
          DebtInstalmentRecord.fromJson(map(i)),
      ],
      paidLoan: {
        for (final pair in list(json['paidLoan']).cast<List<Object?>>())
          pair[0]! as int: pair[1] as int?,
      },
      paidDebt: [for (final t in list(json['paidDebt'])) t! as int],
    );
  }

  /// The row itself, its own transfer partner and loan links included.
  final TransactionRecord row;
  final List<int> tagIds;

  /// Whether it had an eTIMS invoice (a business's cost).
  final bool etims;

  /// The loan made from it ("I lent this"), which Delete took back, and
  /// what was paid on it.
  final LentLoanRecord? loan;

  /// The family debt borrowed in it ("A loan to me"), which Delete took
  /// back, and its agreed instalments; what was paid on it is with
  /// [loanPayments].
  final DebtRecord? debt;
  final List<DebtInstalmentRecord> debtInstalments;
  final List<LoanPaymentRecord> loanPayments;

  /// Other transactions that paid back that loan, which lost the link,
  /// with the category it gave them.
  final Map<int, int?> paidLoan;

  /// Other transactions that paid that debt, which lost the link.
  final List<int> paidDebt;

  /// As Recently deleted keeps it.
  Map<String, Object?> toJson() => {
    'row': row.toJson(),
    'tags': tagIds,
    'etims': etims,
    'loan': loan?.toJson(),
    'payments': [for (final p in loanPayments) p.toJson()],
    'debt': debt?.toJson(),
    'instalments': [for (final i in debtInstalments) i.toJson()],
    'paidLoan': [
      for (final MapEntry(:key, :value) in paidLoan.entries) [key, value],
    ],
    'paidDebt': paidDebt,
  };
}

/// How long Recently deleted keeps a deleted transaction.
const keptDeleted = Duration(days: 30);

/// A deleted transaction as Recently deleted lists it.
class KeptDeletion {
  const KeptDeletion(this.deleted, {required this.deletedAt});

  final DeletedTransaction deleted;
  final DateTime deletedAt;

  /// When it goes for good.
  DateTime get goesAt => deletedAt.add(keptDeleted);
}

/// Edit, Delete and Undo for transactions typed in by hand (decision
/// 0036). Each runs in one database transaction with everything that
/// keeps the books right: the journal reposts the accounts that changed
/// (its triggers mark them), own transfers are unmatched and matched
/// again, savings and SACCO mirrors follow, and a loan made from the row
/// follows it.
class TransactionEdits {
  TransactionEdits(this._db, this._transactions, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final TransactionsRepository _transactions;
  final DateTime Function() _clock;

  Future<TransactionRecord?> _row(int id) => (_db.select(
    _db.transactions,
  )..where((t) => t.id.equals(id))).getSingleOrNull();

  Future<bool> _any(String sql, int id) async =>
      (await _db
          .customSelect(sql, variables: [Variable.withInt(id)])
          .getSingleOrNull()) !=
      null;

  /// Transaction [id], what [rowOrigin] reads of it, and the role it
  /// counts as with nothing hidden; null once it is gone.
  /// [RowFacts.keptToOthers] is left to the caller, which knows the shared
  /// space's members and rule.
  Future<(TransactionRecord, RowFacts, LedgerRole)?> factsOf(int id) async {
    final row = await _row(id);
    if (row == null) return null;
    final account = await (_db.select(
      _db.accounts,
    )..where((a) => a.id.equals(row.accountId))).getSingle();
    final business =
        await _any(
          'SELECT 1 FROM sale_payments WHERE transaction_id = ?1 UNION ALL '
          'SELECT 1 FROM quick_records WHERE transaction_id = ?1 LIMIT 1',
          id,
        ) ||
        await _any(
          'SELECT 1 FROM transactions t JOIN categories c '
          'ON c.id = t.category_override_id WHERE t.id = ?1 '
          "AND t.source = 'manual' AND c.key = '${cashDifferenceSeed.key}'",
          id,
        );
    final entry = (await DriftTransactionsRepository(
      _db,
    ).ledgerEntries(from: _always, to: _never, ids: {id})).single;
    return (
      row,
      RowFacts(
        source: row.source,
        kind: row.kind,
        accountType: account.type,
        onSavingsApp: account.product != null,
        savingsEntry: await isSavingsEntry(_db, id),
        linkId: row.linkId,
        linkedSpaceId: row.linkedSpaceId,
        businessRecord: business,
        quietSide: isQuietSide(row.dedupeKey),
      ),
      roleOf(entry.copyWith(hiddenFromTotals: false)),
    );
  }

  static final _always = DateTime.utc(1970);
  static final _never = DateTime.utc(9999);

  /// Hides read transaction [id] from totals, or counts it again
  /// (decision 0036). Its account's balance, the balance check and its
  /// message stay as they are; the journal posts it against Left out of
  /// totals, and reading its message again leaves it alone.
  Future<void> setHidden(int id, {required bool hidden}) =>
      (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
        TransactionsCompanion(hiddenFromTotals: Value(hidden)),
      );

  /// Whether [id] is a mirror the app keeps for a payment: an entry on a
  /// savings app, a SACCO's deposit, or the side written on an account that
  /// gets no messages. Those follow their payment.
  Future<bool> _isMirror(int id) async {
    if (await isSavingsEntry(_db, id)) return true;
    final key = (await _row(id))?.dedupeKey;
    return (key?.startsWith('sacco-') ?? false) || isQuietSide(key);
  }

  /// Saves [changes] over hand-added transaction [id]. Its tags stay. A
  /// new name lets its category be predicted again, unless the person
  /// chose one. A new amount, date, account or direction unmatches it from
  /// an own transfer and matches it again where it now fits; a loan made
  /// from it takes the new amount and date where they were copied from it.
  /// Returns false when it is gone.
  Future<bool> edit(
    int id,
    TransactionChanges changes,
  ) => _db.transaction(() async {
    final old = await _row(id);
    if (old == null) return false;
    final turned = old.direction != changes.direction;
    final moved =
        turned ||
        old.amountMinor != changes.amountMinor ||
        old.occurredAt != changes.occurredAt ||
        old.accountId != changes.accountId ||
        old.currency != changes.currency;
    final renamed =
        (old.counterpartyName ?? '') != (changes.counterpartyName ?? '');

    // A loan follows only money that still goes its way.
    if (turned || await leavesLoan(_db, old, changes.categoryId)) {
      await unlinkLoan(_db, id);
    } else {
      await _followLoan(old, changes);
    }

    final partner = old.transferPairId;
    final unmatch = moved && partner != null && !await _isMirror(partner);
    if (unmatch) {
      await (_db.update(_db.transactions)
            ..where((t) => t.transferPairId.equals(id)))
          .write(const TransactionsCompanion(transferPairId: Value(null)));
    }
    // Turned round, the side written for it on an account that gets no
    // messages is written again, the other way.
    final rewrite =
        turned &&
        partner != null &&
        isQuietSide((await _row(partner))?.dedupeKey);
    await (_db.update(_db.transactions)..where((t) => t.id.equals(id))).write(
      TransactionsCompanion(
        accountId: Value(changes.accountId),
        occurredAt: Value(changes.occurredAt),
        amountMinor: Value(changes.amountMinor),
        currency: Value(changes.currency),
        direction: Value(changes.direction),
        counterpartyName: Value(changes.counterpartyName),
        categoryOverrideId: Value(changes.categoryId),
        // A kind says which way the money went, such as a Fuliza
        // repayment: turned round, it is plain money in or out.
        kind: turned ? const Value(null) : const Value.absent(),
        // The rate the person got was for the old currency.
        fxRateMicros: old.currency != changes.currency
            ? const Value(null)
            : const Value.absent(),
        fxRateCurrency: old.currency != changes.currency
            ? const Value(null)
            : const Value.absent(),
        transferPairId: unmatch || rewrite
            ? const Value(null)
            : const Value.absent(),
        autoCategoryId: renamed ? const Value(null) : const Value.absent(),
        autoCategorySource: renamed ? const Value(null) : const Value.absent(),
        autoCategoryConfidence: renamed
            ? const Value(null)
            : const Value.absent(),
      ),
    );
    if (rewrite) await removeQuietSides(_db, [id]);
    await linkSavingsPayments(_db, [id]);
    await syncSaccos(_db, transactionIds: [id]);
    await writeQuietSide(_db, id);
    if (unmatch || (moved && old.transferAccountId != null)) {
      final (from, to) = old.occurredAt.isBefore(changes.occurredAt)
          ? (old.occurredAt, changes.occurredAt)
          : (changes.occurredAt, old.occurredAt);
      await _transactions.pairOwnTransfers(
        from: from,
        to: to.add(const Duration(seconds: 1)),
      );
    }
    return true;
  });

  /// A loan lent in [old] ("I lent this"), or a family debt borrowed in it
  /// ("A loan to me"), copied its amount and date: what still matches
  /// them takes [changes]'.
  Future<void> _followLoan(
    TransactionRecord old,
    TransactionChanges changes,
  ) async {
    final out = old.direction == TransactionDirection.outflow;
    if (old.lentLoanId case final loanId? when out) {
      final loan = await (_db.select(
        _db.lentLoans,
      )..where((l) => l.id.equals(loanId))).getSingleOrNull();
      if (loan == null) return;
      final sameDay =
          CalendarDate.local(loan.lentOn) == CalendarDate.local(old.occurredAt);
      await (_db.update(
        _db.lentLoans,
      )..where((l) => l.id.equals(loanId))).write(
        LentLoansCompanion(
          amountMinor: loan.amountMinor == old.amountMinor
              ? Value(changes.amountMinor)
              : const Value.absent(),
          lentOn: sameDay
              ? Value(CalendarDate.local(changes.occurredAt).startInstant)
              : const Value.absent(),
          currency: Value(changes.currency),
        ),
      );
    }
    if (old.debtId case final debtId? when !out) {
      await (_db.update(_db.debts)..where(
            (d) =>
                d.id.equals(debtId) &
                d.isFormal.not() &
                d.startingBalanceMinor.equals(old.amountMinor),
          ))
          .write(
            DebtsCompanion(
              startingBalanceMinor: Value(changes.amountMinor),
              currency: Value(changes.currency),
            ),
          );
    }
  }

  /// Deletes hand-added transaction [id]: its tags go with it, a loan made
  /// from it is taken back as Unlink does, and the other side of an own
  /// transfer is left on its own as "Remove the copy" leaves it. Returns
  /// what it was, for [restore]; null when it is gone already.
  Future<DeletedTransaction?> delete(int id) => _db.transaction(() async {
    final row = await _row(id);
    if (row == null) return null;
    final tags = [
      for (final t in await (_db.select(
        _db.transactionTags,
      )..where((t) => t.transactionId.equals(id))).get())
        t.tagId,
    ];
    final etims = await _any(
      'SELECT 1 FROM etims_costs WHERE transaction_id = ?1',
      id,
    );
    final out = row.direction == TransactionDirection.outflow;
    final loan = row.lentLoanId == null || !out
        ? null
        : await (_db.select(
            _db.lentLoans,
          )..where((l) => l.id.equals(row.lentLoanId!))).getSingleOrNull();
    final debt = row.debtId == null || out
        ? null
        : await (_db.select(_db.debts)
                ..where((d) => d.id.equals(row.debtId!) & d.isFormal.not()))
              .getSingleOrNull();
    final payments =
        await (_db.select(_db.loanPayments)..where(
              (p) => loan == null
                  ? const Constant(false)
                  : p.lentLoanId.equals(loan.id),
            ))
            .get();
    final debtPayments =
        await (_db.select(_db.loanPayments)..where(
              (p) => debt == null
                  ? const Constant(false)
                  : p.debtId.equals(debt.id),
            ))
            .get();
    final instalments =
        await (_db.select(_db.debtInstalments)..where(
              (i) => debt == null
                  ? const Constant(false)
                  : i.debtId.equals(debt.id),
            ))
            .get();
    final paidLoan = loan == null
        ? const <int, int?>{}
        : {
            for (final t
                in await (_db.select(_db.transactions)..where(
                      (t) =>
                          t.lentLoanId.equals(loan.id) & t.id.equals(id).not(),
                    ))
                    .get())
              t.id: t.categoryOverrideId,
          };
    final paidDebt = debt == null
        ? const <int>[]
        : [
            for (final t
                in await (_db.select(_db.transactions)..where(
                      (t) => t.debtId.equals(debt.id) & t.id.equals(id).not(),
                    ))
                    .get())
              t.id,
          ];

    await unlinkLoan(_db, id);
    await (_db.update(_db.transactions)
          ..where((t) => t.transferPairId.equals(id)))
        .write(const TransactionsCompanion(transferPairId: Value(null)));
    await (_db.delete(_db.transactions)..where((t) => t.id.equals(id))).go();
    // A mirror on a savings app or a SACCO goes with its payment, and so
    // does the side written for it on an account that gets no messages.
    await removeQuietSides(_db, [id]);
    await syncSavingsAccounts(_db);
    await syncSaccos(_db, transactionIds: [id]);
    final deleted = DeletedTransaction(
      row: row,
      tagIds: tags,
      etims: etims,
      loan: loan,
      debt: debt,
      debtInstalments: instalments,
      loanPayments: [...payments, ...debtPayments],
      paidLoan: paidLoan,
      paidDebt: paidDebt,
    );
    // Kept for Recently deleted.
    await _db
        .into(_db.deletedTransactions)
        .insertOnConflictUpdate(
          DeletedTransactionsCompanion.insert(
            transactionId: Value(id),
            occurredAt: row.occurredAt,
            deletedAt: _clock(),
            snapshot: jsonEncode(deleted.toJson()),
          ),
        );
    return deleted;
  });

  /// What Recently deleted keeps, newest deletion first.
  Stream<List<KeptDeletion>> watchDeleted() =>
      (_db.select(_db.deletedTransactions)..orderBy([
            (d) => OrderingTerm.desc(d.deletedAt),
            (d) => OrderingTerm.desc(d.transactionId),
          ]))
          .watch()
          .map(
            (rows) => [
              for (final r in rows)
                KeptDeletion(
                  DeletedTransaction.fromJson(
                    (jsonDecode(r.snapshot) as Map).cast<String, Object?>(),
                  ),
                  deletedAt: r.deletedAt,
                ),
            ],
          );

  /// Puts back what Recently deleted kept of transaction [id] (see
  /// [restore]). Returns false when it cannot.
  Future<bool> restoreDeleted(int id) => _db.transaction(() async {
    final kept = await (_db.select(
      _db.deletedTransactions,
    )..where((d) => d.transactionId.equals(id))).getSingleOrNull();
    if (kept == null) return false;
    return restore(
      DeletedTransaction.fromJson(
        (jsonDecode(kept.snapshot) as Map).cast<String, Object?>(),
      ),
    );
  });

  /// Lets go of what Recently deleted keeps of [ids], for good.
  Future<void> forget(Iterable<int> ids) => (_db.delete(
    _db.deletedTransactions,
  )..where((d) => d.transactionId.isIn(ids))).go();

  /// Lets go of every deletion older than [keptDeleted]. Returns how many.
  Future<int> forgetOld() =>
      (_db.delete(_db.deletedTransactions)..where(
            (d) =>
                d.deletedAt.isSmallerThanValue(_clock().subtract(keptDeleted)),
          ))
          .go();

  /// Puts back [deleted] as it was: the same id, tags and links, where
  /// what they point at is still there. Returns false when it cannot come
  /// back: it is back already, or its account is gone.
  Future<bool> restore(DeletedTransaction deleted) => _db.transaction(() async {
    final was = deleted.row;
    if (await _row(was.id) != null) return false;
    await forget([was.id]);
    Future<bool> has(String table, int? id) async =>
        id != null && await _any('SELECT 1 FROM $table WHERE id = ?1', id);
    if (!await has('accounts', was.accountId)) return false;

    if (deleted.loan case final loan? when !await has('lent_loans', loan.id)) {
      await _db.into(_db.lentLoans).insert(loan);
    }
    if (deleted.debt case final debt? when !await has('debts', debt.id)) {
      await _db.into(_db.debts).insert(debt);
      for (final i in deleted.debtInstalments) {
        await _db.into(_db.debtInstalments).insertOnConflictUpdate(i);
      }
    }
    for (final p in deleted.loanPayments) {
      if (!await has('lent_loans', p.lentLoanId) &&
          !await has('debts', p.debtId)) {
        continue;
      }
      await _db.into(_db.loanPayments).insertOnConflictUpdate(p);
    }
    if (deleted.loan case final loan?) {
      for (final MapEntry(key: other, value: category)
          in deleted.paidLoan.entries) {
        await (_db.update(
          _db.transactions,
        )..where((t) => t.id.equals(other) & t.lentLoanId.isNull())).write(
          TransactionsCompanion(
            lentLoanId: Value(loan.id),
            categoryOverrideId: Value(category),
          ),
        );
      }
    }
    if (deleted.debt case final debt?) {
      await (_db.update(_db.transactions)
            ..where((t) => t.id.isIn(deleted.paidDebt) & t.debtId.isNull()))
          .write(TransactionsCompanion(debtId: Value(debt.id)));
    }

    // Its own transfer comes back when the other side is still free.
    final partner = was.transferPairId == null
        ? null
        : await _row(was.transferPairId!);
    final pairs = partner != null && partner.transferPairId == null;
    await _db
        .into(_db.transactions)
        .insert(
          was.copyWith(
            payeeId: Value(
              await has('payees', was.payeeId) ? was.payeeId : null,
            ),
            categoryOverrideId: Value(
              await has('categories', was.categoryOverrideId)
                  ? was.categoryOverrideId
                  : null,
            ),
            autoCategoryId: Value(
              await has('categories', was.autoCategoryId)
                  ? was.autoCategoryId
                  : null,
            ),
            goalId: Value(await has('goals', was.goalId) ? was.goalId : null),
            debtId: Value(await has('debts', was.debtId) ? was.debtId : null),
            lentLoanId: Value(
              await has('lent_loans', was.lentLoanId) ? was.lentLoanId : null,
            ),
            transferAccountId: Value(
              await has('accounts', was.transferAccountId)
                  ? was.transferAccountId
                  : null,
            ),
            transferPairId: Value(pairs ? partner.id : null),
          ),
        );
    if (pairs) {
      await (_db.update(_db.transactions)
            ..where((t) => t.id.equals(partner.id)))
          .write(TransactionsCompanion(transferPairId: Value(was.id)));
    }
    for (final tag in deleted.tagIds) {
      if (!await has('tags', tag)) continue;
      await _db
          .into(_db.transactionTags)
          .insertOnConflictUpdate(
            TransactionTagsCompanion.insert(transactionId: was.id, tagId: tag),
          );
    }
    if (deleted.etims) {
      await _db
          .into(_db.etimsCosts)
          .insertOnConflictUpdate(
            EtimsCostsCompanion.insert(transactionId: Value(was.id)),
          );
    }
    await linkSavingsPayments(_db, [was.id]);
    await syncSaccos(_db, transactionIds: [was.id]);
    await writeQuietSide(_db, was.id);
    return true;
  });
}

final transactionEditsProvider = Provider<TransactionEdits>(
  (ref) => TransactionEdits(
    ref.watch(appDatabaseProvider),
    ref.watch(transactionsRepositoryProvider),
    clock: ref.watch(clockProvider),
  ),
);
