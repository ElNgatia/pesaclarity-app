import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../domain/debts/debt.dart';
import '../../domain/debts/family_loan.dart';
import '../../domain/debts/next_due.dart';
import '../../domain/debts/repayment_matcher.dart';
import '../../domain/payees/payee_identifier.dart';
import '../../domain/time/calendar.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import 'transactions_repository.dart';

/// Debts, their agreed instalments and the repayments linked to them.
abstract interface class DebtsRepository {
  Future<int> add(DebtsCompanion debt);

  /// Adds a debt as the person typed it, with [startingBalanceMinor] owed.
  Future<int> addDetails(
    DebtDetails details, {
    required int startingBalanceMinor,
  });

  /// Adds money borrowed from [lender], a family member or friend.
  Future<int> addFamilyLoan({
    required String lender,
    required int startingBalanceMinor,
  });

  /// Changes a debt's details, such as its lender, rate or minimum.
  Future<void> update(int debtId, DebtsCompanion changes);

  /// Saves [details] as the person typed them for [debtId].
  Future<void> updateDetails(int debtId, DebtDetails details);

  Future<void> remove(int debtId);

  /// Sets when [debtId]'s next instalment is due, as the person typed it on
  /// [setAt], or clears it. A repayment message after [setAt] replaces it.
  Future<void> setNextDue(int debtId, CalendarDate? date, DateTime setAt);

  /// Records a balance the user confirmed on [asOf], such as from a lender
  /// statement. Repayments after it come off it.
  Future<void> confirmBalance(int debtId, int balanceMinor, DateTime asOf);

  /// Replaces the instalments agreed on a family or friend loan.
  Future<void> setInstalments(int debtId, Iterable<DebtInstalment> agreed);

  /// Stores the user's own payoff order; debts left out lose their place.
  Future<void> setCustomOrder(List<int> debtIds);

  Future<List<int>> customOrder();

  /// Links a transaction to the debt it repays, once the user confirms.
  Future<void> linkRepayment(int transactionId, int debtId);

  /// Records a payment made by hand, such as cash handed to a relative, that
  /// no message shows.
  Future<void> recordPayment(int debtId, DateTime paidAt, int amountMinor);

  /// What was first owed on each debt, by id.
  Future<Map<int, int>> startingBalances();

  /// Everything repaid on debts in `[from, to)`, linked or recorded by hand.
  Future<int> repaidBetween(DateTime from, DateTime to);

  /// Every debt with what is owed now: the confirmed balance, or else the
  /// starting balance, less the repayments linked since. Family loans carry
  /// the instalments still to pay as of [today].
  Future<List<Debt>> debts({required CalendarDate today});

  /// Where a family or friend loan stands. Null for an unknown debt.
  Future<FamilyLoanStatus?> familyStatus(int debtId, CalendarDate today);

  /// Suggests which debt each unlinked payment in `[from, to)` repays.
  Future<List<RepaymentSuggestion>> repaymentSuggestions({
    required DateTime from,
    required DateTime to,
    required CalendarDate today,
  });
}

class DriftDebtsRepository implements DebtsRepository {
  DriftDebtsRepository(this._db);

  final AppDatabase _db;

  @override
  Future<int> add(DebtsCompanion debt) => _db
      .into(_db.debts)
      .insert(
        debt.currency.present
            ? debt
            : debt.copyWith(currency: Value(BaseCurrency.code)),
      );

  @override
  Future<int> addDetails(
    DebtDetails details, {
    required int startingBalanceMinor,
  }) => add(
    _typed(details).copyWith(startingBalanceMinor: Value(startingBalanceMinor)),
  );

  @override
  Future<int> addFamilyLoan({
    required String lender,
    required int startingBalanceMinor,
  }) => add(
    DebtsCompanion.insert(
      lender: lender,
      type: DebtType.family,
      startingBalanceMinor: startingBalanceMinor,
      isFormal: const Value(false),
    ),
  );

  @override
  Future<void> update(int debtId, DebtsCompanion changes) =>
      (_db.update(_db.debts)..where((d) => d.id.equals(debtId))).write(changes);

  @override
  Future<void> updateDetails(int debtId, DebtDetails details) =>
      update(debtId, _typed(details));

  /// What the debt sheet changes, as stored.
  static DebtsCompanion _typed(DebtDetails d) => DebtsCompanion(
    lender: Value(d.lender),
    type: Value(d.type),
    annualRateBasisPoints: Value(d.annualRateBasisPoints),
    minimumPaymentMinor: Value(d.minimumPaymentMinor),
    isFormal: Value(d.isFormal),
  );

  @override
  Future<void> remove(int debtId) => _db.transaction(() async {
    await (_db.update(_db.transactions)..where((t) => t.debtId.equals(debtId)))
        .write(const TransactionsCompanion(debtId: Value(null)));
    await (_db.delete(_db.debts)..where((d) => d.id.equals(debtId))).go();
  });

  @override
  Future<void> setNextDue(int debtId, CalendarDate? date, DateTime setAt) =>
      (_db.update(_db.debts)..where((d) => d.id.equals(debtId))).write(
        DebtsCompanion(
          nextDueDay: Value(date == null ? null : dayKey(date)),
          nextDueSetAt: Value(date == null ? null : setAt),
          nextDueTransactionId: const Value(null),
        ),
      );

  @override
  Future<void> confirmBalance(int debtId, int balanceMinor, DateTime asOf) =>
      (_db.update(_db.debts)..where((d) => d.id.equals(debtId))).write(
        DebtsCompanion(
          balanceMinor: Value(balanceMinor),
          balanceAsOf: Value(asOf),
        ),
      );

  @override
  Future<void> setInstalments(int debtId, Iterable<DebtInstalment> agreed) =>
      _db.transaction(() async {
        await (_db.delete(
          _db.debtInstalments,
        )..where((i) => i.debtId.equals(debtId))).go();
        for (final instalment in agreed) {
          await _db
              .into(_db.debtInstalments)
              .insert(
                DebtInstalmentsCompanion.insert(
                  debtId: debtId,
                  dueDate: instalment.dueDate.startInstant,
                  amountMinor: instalment.amountMinor,
                ),
              );
        }
      });

  @override
  Future<void> setCustomOrder(List<int> debtIds) => _db.transaction(() async {
    await _db
        .update(_db.debts)
        .write(const DebtsCompanion(customOrder: Value(null)));
    for (var i = 0; i < debtIds.length; i++) {
      await (_db.update(_db.debts)..where((d) => d.id.equals(debtIds[i])))
          .write(DebtsCompanion(customOrder: Value(i)));
    }
  });

  @override
  Future<List<int>> customOrder() async {
    final rows =
        await (_db.select(_db.debts)
              ..where((d) => d.customOrder.isNotNull())
              ..orderBy([(d) => OrderingTerm.asc(d.customOrder)]))
            .get();
    return [for (final r in rows) r.id];
  }

  @override
  Future<void> linkRepayment(int transactionId, int debtId) =>
      (_db.update(_db.transactions)..where((t) => t.id.equals(transactionId)))
          .write(TransactionsCompanion(debtId: Value(debtId)));

  @override
  Future<void> recordPayment(int debtId, DateTime paidAt, int amountMinor) =>
      _db
          .into(_db.loanPayments)
          .insert(
            LoanPaymentsCompanion.insert(
              debtId: Value(debtId),
              paidOn: paidAt,
              amountMinor: amountMinor,
            ),
          );

  @override
  Future<Map<int, int>> startingBalances() async => {
    for (final row in await _db.select(_db.debts).get())
      row.id: row.startingBalanceMinor,
  };

  @override
  Future<int> repaidBetween(DateTime from, DateTime to) async {
    var total = 0;
    for (final repayments in (await _repaymentsByDebt()).values) {
      for (final r in repayments) {
        if (!r.at.isBefore(from) && r.at.isBefore(to)) total += r.amountMinor;
      }
    }
    return total;
  }

  @override
  Future<List<Debt>> debts({required CalendarDate today}) async {
    final rows = await (_db.select(
      _db.debts,
    )..orderBy([(d) => OrderingTerm.asc(d.id)])).get();
    final instalments = await _instalmentsByDebt();
    final repayments = await _repaymentsByDebt();
    final identifiers = await _identifiersByPayee();
    final sources = await _dueSources(rows);

    return [
      for (final row in rows)
        _toDebt(
          row,
          agreed: instalments[row.id] ?? const [],
          repayments: repayments[row.id] ?? const [],
          identifiers: row.payeeId == null
              ? const []
              : identifiers[row.payeeId] ?? const [],
          today: today,
          dueSource: sources[row.nextDueTransactionId],
        ),
    ];
  }

  /// The message each debt's next due date came from, by transaction id.
  Future<Map<int, DueSource>> _dueSources(List<DebtRecord> debts) async {
    final ids = {
      for (final d in debts)
        if (d.nextDueDay != null && d.nextDueTransactionId != null)
          d.nextDueTransactionId!,
    };
    if (ids.isEmpty) return const {};
    final t = _db.transactions;
    final a = _db.accounts;
    final rows = await (_db.select(t).join([
      innerJoin(a, a.id.equalsExp(t.accountId)),
    ])..where(t.id.isIn(ids))).get();
    return {
      for (final row in rows)
        row.readTable(t).id: DueSource(
          readAt: row.readTable(t).occurredAt,
          institutionId: row.readTable(a).institutionId,
          account: row.readTable(a).name,
        ),
    };
  }

  @override
  Future<FamilyLoanStatus?> familyStatus(int debtId, CalendarDate today) async {
    final row = await (_db.select(
      _db.debts,
    )..where((d) => d.id.equals(debtId))).getSingleOrNull();
    if (row == null) return null;
    return FamilyLoanStatus.of(
      amountMinor: row.startingBalanceMinor,
      agreed: (await _instalmentsByDebt())[debtId] ?? const [],
      payments: _loanPayments((await _repaymentsByDebt())[debtId] ?? const []),
      today: today,
    );
  }

  @override
  Future<List<RepaymentSuggestion>> repaymentSuggestions({
    required DateTime from,
    required DateTime to,
    required CalendarDate today,
  }) async {
    final entries = await DriftTransactionsRepository(_db)
        .ledgerEntries(from: from, to: to);
    final t = _db.transactions;
    final records = {
      for (final r
          in await (_db.select(t)..where(
                (t) =>
                    t.occurredAt.isBiggerOrEqualValue(from) &
                    t.occurredAt.isSmallerThanValue(to),
              ))
              .get())
        r.id: r,
    };
    return suggestRepayments(
      debts: await debts(today: today),
      candidates: [
        for (final entry in entries)
          RepaymentCandidate(
            entry,
            counterparty: _counterparty(records[entry.id]),
          ),
      ],
      linkedEntryIds: {
        for (final r in records.values)
          if (r.debtId != null) r.id,
      },
    );
  }

  Future<Map<int, List<DebtInstalment>>> _instalmentsByDebt() async {
    final byDebt = <int, List<DebtInstalment>>{};
    for (final row in await _db.select(_db.debtInstalments).get()) {
      (byDebt[row.debtId] ??= []).add(
        DebtInstalment(
          dueDate: CalendarDate.local(row.dueDate),
          amountMinor: row.amountMinor,
        ),
      );
    }
    return byDebt;
  }

  /// Outflows linked to each debt and payments recorded by hand, oldest
  /// first.
  Future<Map<int, List<_Repayment>>> _repaymentsByDebt() async {
    final rows =
        await (_db.select(_db.transactions)
              ..where(
                (t) =>
                    t.debtId.isNotNull() &
                    t.direction.equalsValue(TransactionDirection.outflow),
              )
              ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)]))
            .get();
    final byDebt = <int, List<_Repayment>>{};
    for (final row in rows) {
      (byDebt[row.debtId!] ??= []).add((
        at: row.occurredAt,
        amountMinor: row.amountMinor,
      ));
    }
    final manual = await (_db.select(
      _db.loanPayments,
    )..where((p) => p.debtId.isNotNull())).get();
    for (final row in manual) {
      (byDebt[row.debtId!] ??= []).add((
        at: row.paidOn,
        amountMinor: row.amountMinor,
      ));
    }
    for (final list in byDebt.values) {
      list.sort((a, b) => a.at.compareTo(b.at));
    }
    return byDebt;
  }

  Future<Map<int, List<PayeeIdentifier>>> _identifiersByPayee() async {
    final byPayee = <int, List<PayeeIdentifier>>{};
    for (final row in await _db.select(_db.payeeIdentifiers).get()) {
      (byPayee[row.payeeId] ??= []).add(
        PayeeIdentifier.stored(row.kind, row.value),
      );
    }
    return byPayee;
  }
}

Debt _toDebt(
  DebtRecord row, {
  required List<DebtInstalment> agreed,
  required List<_Repayment> repayments,
  required List<PayeeIdentifier> identifiers,
  required CalendarDate today,
  DueSource? dueSource,
}) {
  final asOf = row.balanceAsOf;
  final base = row.balanceMinor ?? row.startingBalanceMinor;
  final repaid = repayments
      .where((r) => asOf == null || !r.at.isBefore(asOf))
      .fold(0, (sum, r) => sum + r.amountMinor);
  final owed = base > repaid ? base - repaid : 0;

  final remainingInstalments = agreed.isEmpty
      ? const <DebtInstalment>[]
      : FamilyLoanStatus.of(
          amountMinor: row.startingBalanceMinor,
          agreed: agreed,
          payments: _loanPayments(repayments),
          today: today,
        ).remainingInstalments;

  return Debt(
    id: row.id,
    lender: row.lender,
    type: row.type,
    balanceMinor: owed,
    currency: row.currency,
    annualRateBasisPoints: row.annualRateBasisPoints ?? 0,
    minimumPaymentMinor: row.minimumPaymentMinor,
    isFormal: row.isFormal,
    instalments: remainingInstalments,
    payeeId: row.payeeId,
    identifiers: identifiers,
    nextDue: _nextDue(row, repayments, dueSource),
    lastPayment: repayments.isEmpty
        ? null
        : (
            date: CalendarDate.local(repayments.last.at),
            amountMinor: repayments.last.amountMinor,
          ),
  );
}

/// When [row]'s next instalment is due, and whether a repayment has come in
/// since that day.
NextDue? _nextDue(
  DebtRecord row,
  List<_Repayment> repayments,
  DueSource? source,
) {
  final key = row.nextDueDay;
  if (key == null) return null;
  final date = fromDayKey(key);
  return NextDue(
    date: date,
    paidSince: repayments.any((r) => !CalendarDate.local(r.at).isBefore(date)),
    source: row.nextDueTransactionId == null ? null : source,
  );
}

typedef _Repayment = ({DateTime at, int amountMinor});

List<LoanPayment> _loanPayments(List<_Repayment> repayments) => [
  for (final r in repayments)
    LoanPayment(date: CalendarDate.local(r.at), amountMinor: r.amountMinor),
];

PayeeIdentifier? _counterparty(TransactionRecord? record) {
  final kind = record?.counterpartyKind;
  final value = record?.counterpartyValue;
  if (kind == null || value == null) return null;
  return PayeeIdentifier.stored(kind, value);
}

final debtsRepositoryProvider = Provider<DebtsRepository>(
  (ref) => DriftDebtsRepository(ref.watch(appDatabaseProvider)),
);
