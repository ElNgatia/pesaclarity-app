import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/hours/hours.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/domain/wrapped/money_type.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';

var _id = 0;

LedgerEntry _e(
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
  id: ++_id,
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

/// A synthetic year: pay on the 1st, groceries weekly, rent by paybill,
/// money home to Mum, a December spike.
List<LedgerEntry> _year(int year, {int pay = 100000, int mum = 8000}) => [
  for (var m = 1; m <= 12; m++) ...[
    _e(
      CalendarDate(year, m, 1),
      pay,
      inflow: true,
      kind: TransactionKind.received,
      payee: 'Employer',
      type: CategoryType.income,
    ),
    _e(
      CalendarDate(year, m, 2),
      30000,
      kind: TransactionKind.paybill,
      payee: 'Rent paybill',
      categoryId: 2,
    ),
    _e(
      CalendarDate(year, m, 5),
      mum,
      kind: TransactionKind.sent,
      payee: 'Mum',
      leak: LeakType.family,
      fee: 100,
    ),
    for (final d in [6, 13, 20, 27])
      _e(CalendarDate(year, m, d), 4000, payee: 'Naivas', categoryId: 1),
    if (m == 12)
      _e(CalendarDate(year, m, 15), 40000, payee: 'Naivas', categoryId: 1),
  ],
];

void main() {
  const keys = {1: 'groceries', 2: 'rent'};

  test('a year against the one before', () {
    final review = YearReview.of(
      [..._year(2025, pay: 80000), ..._year(2026)],
      year: 2026,
      today: CalendarDate(2026, 12, 31),
      categoryKeys: keys,
      name: 'Amani',
    );
    final now = review.now;
    expect(review.before, isNotNull);
    expect(review.soFar, isFalse);
    expect(now.topMonth, 12);
    expect(now.quizMonths, contains(12));
    expect(now.quizMonths, hasLength(3));
    expect(now.places.first.name, 'Rent paybill');
    expect(now.places[1].generic, 'a supermarket');
    expect(now.people.single.generic, 'a family member');
    expect(now.people.single.count, 12);
    expect(now.chargesMinor, 12 * 10000);
    expect(review.inChangePercent, 25);
    expect(now.daysLasted, isNotNull);
    expect(review.cards, containsAll([WrapCard.quiz, WrapCard.leaks]));
    expect(review.cards, isNot(contains(WrapCard.business)));
  });

  test('any past year compares with the year before it', () {
    final review = YearReview.of(
      [..._year(2024), ..._year(2025), ..._year(2026)],
      year: 2025,
      today: CalendarDate(2026, 6, 1),
      categoryKeys: keys,
    );
    expect(review.year, 2025);
    expect(review.now.to, CalendarDate(2026, 1, 1));
    expect(review.before!.from, CalendarDate(2024, 1, 1));
    expect(review.before!.to, CalendarDate(2025, 1, 1));
    expect(review.inChangePercent, 0);
  });

  test('a first year has no comparisons, a short one is "so far"', () {
    final review = YearReview.of(
      _year(2026).where((e) => e.date.month >= 11),
      year: 2026,
      today: CalendarDate(2026, 12, 5),
    );
    expect(review.before, isNull);
    expect(review.soFar, isTrue);
    expect(review.cards, isNot(contains(WrapCard.quiz)));
  });

  test('when it shows and opens by itself', () {
    expect(wrapYearOn(CalendarDate(2026, 12, 1)), 2026);
    expect(wrapYearOn(CalendarDate(2027, 1, 31)), 2026);
    expect(wrapYearOn(CalendarDate(2026, 11, 30)), isNull);
    bool opens(CalendarDate d, Set<int> seen) =>
        wrapOpensItself(d, seenYears: seen, hasTransactions: true);
    expect(opens(CalendarDate(2026, 12, 3), {}), isTrue);
    expect(opens(CalendarDate(2026, 12, 3), {2026}), isFalse);
    expect(opens(CalendarDate(2026, 11, 3), {}), isFalse);
    expect(opens(CalendarDate(2027, 1, 3), {}), isFalse);
    expect(
      wrapOpensItself(
        CalendarDate(2026, 12, 3),
        seenYears: {},
        hasTransactions: false,
      ),
      isFalse,
    );
  });

  test('a business year', () {
    final b = BusinessYear.of(
      'Studio',
      hours: [
        for (var d = 1; d <= 3; d++)
          HourEntry(
            id: d,
            client: 'Acme',
            project: 'Backend',
            what: 'Build',
            day: CalendarDate(2026, 3, d),
            minutes: 480,
          ),
      ],
      invoices: [
        (
          issuedOn: CalendarDate(2026, 3, 5),
          dueOn: CalendarDate(2026, 4, 5),
          amountMinor: 1000000,
          currency: 'KES',
          paidOn: CalendarDate(2026, 4, 1),
        ),
        (
          issuedOn: CalendarDate(2026, 5, 5),
          dueOn: CalendarDate(2026, 6, 5),
          amountMinor: 500000,
          currency: 'KES',
          paidOn: CalendarDate(2026, 7, 1),
        ),
      ],
      entries: const [],
      from: CalendarDate(2026, 1, 1),
      to: CalendarDate(2026, 12, 6),
      compare: false,
    );
    expect(b.daysWorked, 3);
    expect(b.minutes, 1440);
    expect(b.busiestProject, 'Backend');
    expect(b.invoices, 2);
    expect(b.paidOnTime, 1);
    expect(b.invoiced['KES'], 1500000);
    expect(b.profitChangePercent, isNull);
  });

  test('everyday equivalents', () {
    expect(everydayOf(2400000), (count: 8, what: 'months of home internet'));
    expect(everydayOf(60000), (count: 4, what: 'plates of chips'));
  });

  group('money types', () {
    MoneyPattern p({
      double family = 0,
      double bills = 0,
      double saved = 0,
      double weekend = 0,
      double cash = 0,
      double business = 0,
      double? spread,
    }) => (
      familyShare: family,
      billShare: bills,
      savedShare: saved,
      weekendShare: weekend,
      cashShare: cash,
      businessShare: business,
      monthlySpread: spread,
    );

    test('each rule picks its type', () {
      expect(pickMoneyType(p(family: 0.4)).type, MoneyType.provider);
      expect(pickMoneyType(p(bills: 0.6)).type, MoneyType.billPayer);
      expect(pickMoneyType(p(saved: 0.3)).type, MoneyType.steadySaver);
      expect(pickMoneyType(p(weekend: 0.5)).type, MoneyType.weekendSpender);
      expect(pickMoneyType(p(cash: 0.5)).type, MoneyType.cashMover);
      expect(pickMoneyType(p(business: 0.6)).type, MoneyType.hustler);
      expect(pickMoneyType(p(spread: 0.05)).type, MoneyType.planner);
      expect(pickMoneyType(p()).type, MoneyType.balancer);
    });

    test('near miss is the runner-up within reach', () {
      final pick = pickMoneyType(p(family: 0.4, saved: 0.18));
      expect(pick.type, MoneyType.provider);
      expect(pick.nearMiss, MoneyType.steadySaver);
      expect(pickMoneyType(p(family: 0.4)).nearMiss, isNull);
      expect(pickMoneyType(p(cash: 0.2)).nearMiss, MoneyType.cashMover);
    });

    test('a year with money home is The Provider', () {
      final review = YearReview.of(
        _year(2026, mum: 40000),
        year: 2026,
        today: CalendarDate(2026, 12, 31),
      );
      expect(review.now.moneyType.type, MoneyType.provider);
    });
  });
}
