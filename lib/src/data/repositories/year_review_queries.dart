import 'package:drift/drift.dart';

import '../../domain/time/calendar.dart';
import '../../domain/wrapped/year_review.dart';
import '../database/app_database.dart';
import 'invoices_repository.dart';

/// The invoices in [db] issued from [from], each with the day it was paid
/// in full: the sale's day for what was paid on the spot, the payment's day
/// for what was paid on credit later.
Future<List<WrapInvoice>> wrapInvoices(
  AppDatabase db, {
  required CalendarDate from,
}) async {
  final invoices = [
    for (final i in await DriftInvoicesRepository(db).all())
      if (!i.issuedOn.isBefore(from)) i,
  ];
  final saleIds = {for (final i in invoices) ?i.saleId};
  final sales = {
    for (final s in await (db.select(
      db.sales,
    )..where((s) => s.id.isIn(saleIds))).get())
      s.id: s,
  };
  final payments = await (db.select(
    db.salePayments,
  )..where((p) => p.saleId.isIn(saleIds))).get();
  final loans = {for (final p in payments) ?p.lentLoanId};
  final later = await (db.select(
    db.loanPayments,
  )..where((p) => p.lentLoanId.isIn(loans))).get();
  final paidBySale = <int, List<(DateTime, int)>>{};
  for (final p in payments) {
    final list = paidBySale.putIfAbsent(p.saleId, () => []);
    if (p.lentLoanId == null) {
      list.add((sales[p.saleId]!.soldAt, p.amountMinor));
      continue;
    }
    for (final l in later) {
      if (l.lentLoanId == p.lentLoanId) list.add((l.paidOn, l.amountMinor));
    }
  }
  CalendarDate? paidOn(int? saleId, int total) {
    final list = [...?paidBySale[saleId]]..sort((a, b) => a.$1.compareTo(b.$1));
    var sum = 0;
    for (final (at, minor) in list) {
      sum += minor;
      if (sum >= total) return CalendarDate.local(at);
    }
    return null;
  }

  return [
    for (final i in invoices)
      (
        issuedOn: i.issuedOn,
        dueOn: i.dueOn,
        amountMinor: i.totals.toPayMinor,
        currency: i.currency,
        paidOn: paidOn(i.saleId, i.totals.toPayMinor),
      ),
  ];
}

/// The calendar years, in the person's time zone, that have any
/// transaction in [db].
Future<Set<int>> yearsWithTransactions(AppDatabase db) async {
  final offset = UserTimeZone.currentOffset.inSeconds;
  final rows = await db
      .customSelect(
        "SELECT DISTINCT CAST(strftime('%Y', occurred_at + ?, 'unixepoch') "
        'AS INTEGER) AS y FROM transactions',
        variables: [Variable.withInt(offset)],
        readsFrom: {db.transactions},
      )
      .get();
  return {for (final r in rows) ?r.readNullable<int>('y')};
}

/// The categories' keys in [db], by id.
Future<Map<int, String>> categoryKeys(AppDatabase db) async => {
  for (final c in await db.select(db.categories).get()) c.id: ?c.key,
};
