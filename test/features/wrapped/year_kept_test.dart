import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/domain/wrapped/money_type.dart';
import 'package:pesaclarity/src/domain/wrapped/year_figures.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/wrapped_cards.dart';

var _id = 0;

LedgerEntry _e(
  CalendarDate day,
  int shillings, {
  required TransactionKind kind,
  bool inflow = false,
  String? payee,
  CategoryType? type,
  int? transferAccount,
  LeakType leak = LeakType.none,
  bool reversedPair = false,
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
  categoryType: type,
  transferAccountId: transferAccount,
  leakType: leak,
  reversedPair: reversedPair,
);

Iterable<CalendarDate> _days(int year) sync* {
  for (
    var d = CalendarDate(year, 1, 1);
    d.isBefore(CalendarDate(year + 1, 1, 1));
    d = d.addDays(1)
  ) {
    yield d;
  }
}

/// A synthetic 2025: three M-Pesa receipts a day from people (no payee
/// named yet), four salary credits, own-account transfers both ways, Fuliza
/// draws, savings moves and a reversal. Spending on weekdays and money sent
/// home monthly.
List<LedgerEntry> _year2025() => [
  for (final d in _days(2025)) ...[
    for (var i = 0; i < 3; i++)
      _e(d, 1000, kind: TransactionKind.received, inflow: true),
    if (d.weekday <= 5)
      _e(d, 2500, kind: TransactionKind.till, type: CategoryType.expense),
  ],
  for (final m in [3, 6, 9, 12])
    _e(
      CalendarDate(2025, m, 25),
      50000,
      kind: TransactionKind.received,
      inflow: true,
      payee: 'Employer',
      type: CategoryType.income,
    ),
  for (var m = 1; m <= 12; m++) ...[
    // Own accounts: bank to M-Pesa and back.
    _e(
      CalendarDate(2025, m, 10),
      100000,
      kind: TransactionKind.bank,
      inflow: true,
      transferAccount: 2,
    ),
    _e(
      CalendarDate(2025, m, 11),
      100000,
      kind: TransactionKind.bank,
      transferAccount: 2,
    ),
    _e(
      CalendarDate(2025, m, 12),
      5000,
      kind: TransactionKind.fulizaDraw,
      inflow: true,
    ),
    // Into M-Shwari, and some of it back out.
    _e(
      CalendarDate(2025, m, 15),
      20000,
      kind: TransactionKind.paybill,
      payee: 'M-Shwari',
      type: CategoryType.savings,
    ),
    _e(
      CalendarDate(2025, m, 16),
      10000,
      kind: TransactionKind.received,
      inflow: true,
      payee: 'M-Shwari',
      type: CategoryType.savings,
    ),
    _e(
      CalendarDate(2025, m, 5),
      10000,
      kind: TransactionKind.sent,
      payee: 'Brother',
      type: CategoryType.expense,
      leak: LeakType.family,
    ),
  ],
  _e(
    CalendarDate(2025, 7, 7),
    2000,
    kind: TransactionKind.reversal,
    inflow: true,
  ),
  // A December spike, so the months are not all alike.
  _e(
    CalendarDate(2025, 12, 20),
    60000,
    kind: TransactionKind.till,
    type: CategoryType.expense,
  ),
  // A payment and the reversal that took it back: together, nothing.
  _e(
    CalendarDate(2025, 8, 8),
    30000,
    kind: TransactionKind.till,
    reversedPair: true,
  ),
  _e(
    CalendarDate(2025, 8, 8),
    30000,
    kind: TransactionKind.reversal,
    inflow: true,
    reversedPair: true,
  ),
];

YearReview _review(List<LedgerEntry> entries) =>
    YearReview.of(entries, year: 2025, today: CalendarDate(2026, 12, 7));

void main() {
  group('keptPercentOf', () {
    test('is clamped to 0 to 100', () {
      expect(keptPercentOf(inMinor: 100, outMinor: 1800), 0);
      expect(keptPercentOf(inMinor: 1000, outMinor: 600), 40);
      expect(keptPercentOf(inMinor: 1000, outMinor: 0), 100);
    });

    test('is null when the inputs cannot give an answer', () {
      expect(keptPercentOf(inMinor: 0, outMinor: 500), isNull);
      expect(keptPercentOf(inMinor: -5, outMinor: 0), isNull);
      expect(keptPercentOf(inMinor: 1000, outMinor: -1), isNull);
    });
  });

  test('a year of receipts from people: brought in, kept and type agree', () {
    final r = _review(_year2025());
    final f = r.now;
    // The owner's rule, at the ledger level: every inflow, whatever its
    // label. 3 x 1,000 a day, 4 x 50,000 salary, 12 x 5,000 Fuliza and
    // 12 x 10,000 back from M-Shwari. Own-account moves and the reversed
    // pair stay out.
    expect(
      f.inMinor,
      (365 * 3 * 1000 + 4 * 50000 + 12 * 5000 + 12 * 10000) * 100,
    );
    // Every outflow: 261 weekdays x 2,500, 12 x 10,000 sent home, a 60,000 spike and
    // 12 x 20,000 into M-Shwari, less the 2,000 reversal netted against it.
    expect(
      f.outMinor,
      (261 * 2500 + 12 * 10000 + 12 * 20000 + 60000 - 2000) * 100,
    );
    expect(f.keptPercent, 27);

    expect(f.pattern.savedShare, closeTo(0.27, 1e-9));
    expect(f.moneyType.type, MoneyType.steadySaver);

    final moneyIn = moneyInCard(r).summary;
    expect(moneyIn, contains('KES 1,475,000'));
    expect(moneyIn, contains('You kept 27% of it'));
    final type = moneyTypeCard(r, open: true, onOpen: () {}).summary;
    expect(type, contains('The Steady Saver'));
    expect(type, contains('You kept 27% of money in.'));

    for (final hidden in [true, false]) {
      final rows = Map.fromEntries(
        shareRows(r, hidden: hidden).map((x) => MapEntry(x.$1, x.$2)),
      );
      expect(rows['Kept'], '27%');
      expect(rows['Big day'], endsWith('days'));
      // Salary is under 40% of any month's money in, so there is no clear
      // payday: the row is left out rather than showing a made-up figure.
      expect(f.daysLasted, isNull);
      expect(rows.containsKey('Pay lasted'), isFalse);
      expect(rows['Top person'], hidden ? 'a family member' : 'Brother');
      expect(rows.keys.where((k) => k.endsWith(' person')), ['Top person']);
    }
  });

  test('nothing depends on tagging money as income', () {
    final tagged = _review(_year2025()).now;
    final untagged = _review([
      for (final e in _year2025())
        e.transferAccountId != null
            ? e
            : _e(
                e.date,
                e.amountMinor ~/ 100,
                kind: e.kind,
                inflow: e.isInflow,
                reversedPair: e.reversedPair,
              ),
    ]).now;
    expect(untagged.inMinor, tagged.inMinor);
    expect(untagged.outMinor, tagged.outMinor);
    expect(untagged.keptPercent, tagged.keptPercent);
  });

  test('spending more than came in is never The Steady Saver', () {
    final r = _review([
      _e(
        CalendarDate(2025, 3, 1),
        7027,
        kind: TransactionKind.received,
        inflow: true,
        payee: 'Employer',
        type: CategoryType.income,
      ),
      for (final d in _days(2025))
        _e(d, 300, kind: TransactionKind.till, type: CategoryType.expense),
      for (var m = 1; m <= 12; m++)
        _e(
          CalendarDate(2025, m, 15),
          10000,
          kind: TransactionKind.paybill,
          payee: 'M-Shwari',
          type: CategoryType.savings,
        ),
    ]);
    expect(r.now.keptPercent, 0);
    expect(r.now.pattern.savedShare, 0);
    final pick = r.now.moneyType;
    expect(pick.type, isNot(MoneyType.steadySaver));
    expect(pick.nearMiss, isNot(MoneyType.steadySaver));
    expect(moneyInCard(r).summary, contains('You kept 0% of it'));
    expect(shareRows(r, hidden: true), contains(('Kept', '0%')));
  });

  test('nothing in shows no kept figure anywhere', () {
    final r = _review([
      for (final d in _days(2025).take(40))
        _e(d, 300, kind: TransactionKind.till, type: CategoryType.expense),
    ]);
    expect(r.now.keptPercent, isNull);
    expect(moneyInCard(r).summary, isNot(contains('kept')));
    expect(
      shareRows(r, hidden: false).map((x) => x.$1),
      isNot(contains('Kept')),
    );
  });
}
