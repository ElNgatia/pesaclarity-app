import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';

/// A made-up person's year and the one before: pay on the 1st, rent by
/// paybill, money home to Mum, groceries weekly, a December spike, a few
/// Fuliza draws. Synthetic: no real names or figures.
YearReview sampleYearReview({
  int year = 2026,
  CalendarDate? today,
  String? name = 'Amani',
  List<BusinessYear> businesses = const [],
}) {
  var id = 0;
  LedgerEntry e(
    CalendarDate day,
    int shillings, {
    TransactionKind kind = TransactionKind.till,
    bool inflow = false,
    String? payee,
    int? categoryId,
    CategoryType? type = CategoryType.expense,
    LeakType leak = LeakType.none,
    int fee = 0,
  }) => LedgerEntry(
    id: ++id,
    accountId: 1,
    occurredAt: day.startInstant.add(const Duration(hours: 10)),
    amountMinor: shillings * 100,
    direction: inflow
        ? TransactionDirection.inflow
        : TransactionDirection.outflow,
    kind: kind,
    payeeName: payee,
    payeeId: payee?.hashCode,
    categoryId: categoryId,
    categoryType: type,
    leakType: leak,
    feeMinor: fee * 100,
  );
  final entries = [
    for (final y in [year - 1, year])
      for (var m = 1; m <= 12; m++) ...[
        e(
          CalendarDate(y, m, 1),
          y == year ? 120000 : 100000,
          inflow: true,
          kind: TransactionKind.received,
          payee: 'Employer',
          type: CategoryType.income,
        ),
        e(
          CalendarDate(y, m, 2),
          30000,
          kind: TransactionKind.paybill,
          payee: 'Rent paybill',
          categoryId: 2,
        ),
        e(
          CalendarDate(y, m, 5),
          y == year ? 12000 : 9000,
          kind: TransactionKind.sent,
          payee: 'Mum',
          leak: LeakType.family,
          fee: 110,
        ),
        for (final d in [6, 13, 20, 27])
          e(CalendarDate(y, m, d), 4000, payee: 'Naivas', categoryId: 1),
        e(CalendarDate(y, m, 18), 2500, payee: 'Shell', categoryId: 3),
        if (m == 4)
          e(
            CalendarDate(y, m, 9),
            45000,
            kind: TransactionKind.paybill,
            payee: 'School fees',
            categoryId: 4,
          ),
        if (m.isOdd && y == year - 1)
          e(
            CalendarDate(y, m, 28),
            500,
            kind: TransactionKind.fulizaDraw,
            inflow: true,
            type: null,
            fee: 5,
          ),
      ],
  ];
  return YearReview.of(
    entries,
    year: year,
    today: today ?? CalendarDate(year, 12, 5),
    categoryKeys: const {
      1: 'groceries',
      2: 'rent',
      3: 'fuel',
      4: 'school_fees',
    },
    businesses: businesses,
    name: name,
  );
}

/// A made-up services business's year.
BusinessYear sampleBusinessYear() => const BusinessYear(
  name: 'Amani Studio',
  daysWorked: 182,
  minutes: 1240 * 60,
  clients: 3,
  busiestProject: 'Website',
  busiestMinutes: 410 * 60,
  invoiced: {'KES': 98000000},
  invoices: 12,
  paidOnTime: 9,
  profitMinor: 54000000,
  profitBeforeMinor: 43000000,
);
