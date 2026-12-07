import 'dart:math' as math;

import '../enums.dart';
import '../ledger/fuliza.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';
import 'money_type.dart';

/// A place or person money went to often, with a name that gives nothing
/// away for sharing.
typedef YearPayee = ({String name, String generic, int count, int amountMinor});

/// The money of one stretch of a year, from [from] up to (not including)
/// [to]: what came in and went out, by month and weekday, the places and
/// people it went to, the small leaks and the quiet days. Every figure
/// counts at the ledger level (see `ledgerInOf` and `ledgerOutOf`): every
/// inflow is money in and every outflow money out, whatever its label;
/// only moves between the person's own accounts and reversals netted
/// against their original stay out.
class YearFigures {
  const YearFigures({
    required this.from,
    required this.to,
    required this.transactions,
    required this.inMinor,
    required this.outMinor,
    required this.savedMinor,
    required this.monthlyOutMinor,
    required this.weekdayOutMinor,
    required this.places,
    required this.people,
    required this.chargesMinor,
    required this.exchangeMinor,
    required this.fulizaFeesMinor,
    required this.fulizaDraws,
    required this.noSpendDays,
    required this.longestRun,
    required this.longestRunStart,
    required this.daysLasted,
    required this.pattern,
  });

  /// Works out the stretch from [entries], which should reach back a month
  /// before [from] so Fuliza repayments find their draws. [businessInMinor]
  /// is what the person's business spaces brought in over the same days;
  /// [categoryKeys] are the categories' keys by id, for the names that
  /// give nothing away.
  factory YearFigures.of(
    Iterable<LedgerEntry> entries, {
    required CalendarDate from,
    required CalendarDate to,
    int businessInMinor = 0,
    Map<int, String> categoryKeys = const {},
  }) {
    final all = entries.where((e) => !e.isBalanceRecord).toList()
      ..sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    final fuliza = FulizaLedger.of(all);
    final monthly = List.filled(12, 0);
    final weekday = List.filled(7, 0);
    final byDay = <CalendarDate, int>{};
    final places = <String, _Tally>{};
    final people = <String, _Tally>{};
    final incomes = <LedgerEntry>[];
    var count = 0, income = 0, out = 0, saved = 0;
    var charges = 0, exchange = 0, fulizaFees = 0, draws = 0;
    var family = 0, bills = 0, cash = 0;
    for (final e in all) {
      final date = e.date;
      if (date.isBefore(from) || !date.isBefore(to)) continue;
      // A split payment is one transaction, however many parts it has.
      if ((e.splitIndex ?? 0) == 0) count++;
      final fees = _feesOf(e, fuliza);
      final ledgerIn = ledgerInOf(e);
      income += ledgerIn;
      if (ledgerIn > 0) incomes.add(e);
      final ledgerOut = ledgerOutOf(e);
      // What went to a place or person, without its charge.
      final spent = e.isOutflow && ledgerOut > 0 ? e.amountMinor : 0;
      out += ledgerOut;
      charges += fees.charges - (e.exchangeCostMinor ?? 0);
      exchange += e.exchangeCostMinor ?? 0;
      fulizaFees += fees.fuliza;
      if (e.kind == TransactionKind.fulizaDraw) draws++;
      if (roleOf(e) == LedgerRole.saving || isSavedByTransfer(e)) {
        saved += e.amountMinor;
      }
      if (e.kind == TransactionKind.withdrawal && ledgerOut > 0) {
        cash += e.amountMinor;
      }
      final day = ledgerOut;
      monthly[date.month - 1] += day;
      weekday[date.weekday - 1] += day;
      byDay[date] = (byDay[date] ?? 0) + day;
      if (spent <= 0) continue;
      if (e.kind == TransactionKind.paybill) bills += spent;
      final name = e.payeeName ?? e.counterpartyName;
      if (name == null || name.trim().isEmpty) continue;
      final key = categoryKeys[e.categoryId];
      if (e.kind == TransactionKind.sent) {
        final isFamily =
            e.leakType == LeakType.family || key == 'family_support';
        if (isFamily) family += spent;
        people
            .putIfAbsent(name, () => _Tally(_personWord(e.leakType, isFamily)))
            .add(spent);
      } else {
        places.putIfAbsent(name, () => _Tally(_placeWord(key))).add(spent);
      }
    }
    final quiet = _quietDays(byDay, from, to);
    final months = [
      for (var m = 0; m < 12; m++)
        if (monthly[m] > 0) monthly[m],
    ];
    double share(int part, int whole) =>
        whole <= 0 ? 0 : (part / whole).clamp(0.0, 1.0);
    final kept = keptPercentOf(inMinor: income, outMinor: out);
    return YearFigures(
      from: from,
      to: to,
      transactions: count,
      inMinor: income,
      outMinor: out,
      savedMinor: saved,
      monthlyOutMinor: monthly,
      weekdayOutMinor: weekday,
      places: _top(places),
      people: _top(people),
      chargesMinor: charges,
      exchangeMinor: exchange,
      fulizaFeesMinor: fulizaFees,
      fulizaDraws: draws,
      noSpendDays: quiet.days,
      longestRun: quiet.run,
      longestRunStart: quiet.start,
      daysLasted: _daysLasted(incomes, byDay, to),
      pattern: (
        familyShare: share(family, out),
        billShare: share(bills, out),
        savedShare: (kept ?? 0) / 100,
        weekendShare: share(weekday[5] + weekday[6], out),
        cashShare: share(cash, out),
        businessShare: share(businessInMinor, income + businessInMinor),
        monthlySpread: _spread(months),
      ),
    );
  }

  final CalendarDate from;
  final CalendarDate to;
  final int transactions;
  final int inMinor;

  /// Spending with every fee and Fuliza charge.
  final int outMinor;

  /// Put into savings.
  final int savedMinor;

  /// Spent in each month, January first.
  final List<int> monthlyOutMinor;

  /// Spent on each weekday, Monday first.
  final List<int> weekdayOutMinor;

  /// Up to five places spent at most, by amount.
  final List<YearPayee> places;

  /// Up to five people sent most, by amount.
  final List<YearPayee> people;

  /// Transaction costs and charges, other than exchange and Fuliza.
  final int chargesMinor;

  /// What exchanging between currencies cost.
  final int exchangeMinor;
  final int fulizaFeesMinor;
  final int fulizaDraws;

  /// Days over with nothing spent, and the longest run of them.
  final int noSpendDays;
  final int longestRun;
  final CalendarDate? longestRunStart;

  /// How many days, on average, pay lasted until the next payday; null
  /// with fewer than two paydays.
  final int? daysLasted;
  final MoneyPattern pattern;

  MoneyTypePick get moneyType => pickMoneyType(pattern);

  int get keptMinor => inMinor - outMinor;

  /// The part of money in kept, in whole percent (see [keptPercentOf]).
  int? get keptPercent => keptPercentOf(inMinor: inMinor, outMinor: outMinor);

  int get leaksMinor => chargesMinor + exchangeMinor + fulizaFeesMinor;

  /// The month (1 to 12) spent most in; null when nothing was spent.
  int? get topMonth {
    var best = 0;
    for (var m = 1; m < 12; m++) {
      if (monthlyOutMinor[m] > monthlyOutMinor[best]) best = m;
    }
    return monthlyOutMinor[best] > 0 ? best + 1 : null;
  }

  /// The weekday (1 Monday to 7 Sunday) spent most on; null when nothing
  /// was spent.
  int? get topWeekday {
    var best = 0;
    for (var d = 1; d < 7; d++) {
      if (weekdayOutMinor[d] > weekdayOutMinor[best]) best = d;
    }
    return weekdayOutMinor[best] > 0 ? best + 1 : null;
  }

  /// Months with any spending.
  int get monthsSpent => monthlyOutMinor.where((m) => m > 0).length;

  /// The quiz's three months, in calendar order: the month spent most in
  /// and the next two biggest; null with under three months of spending.
  List<int>? get quizMonths {
    if (monthsSpent < 3) return null;
    final order = [for (var m = 1; m <= 12; m++) m]
      ..sort((a, b) {
        final by = monthlyOutMinor[b - 1].compareTo(monthlyOutMinor[a - 1]);
        return by != 0 ? by : a.compareTo(b);
      });
    return order.take(3).toList()..sort();
  }
}

/// The part of [inMinor] not spent, in whole percent from 0 to 100: the one
/// kept figure every slide, the money type and the share card show. Money
/// put into savings stays kept, as it is never spending. Null when the
/// figures cannot give an honest answer: nothing came in, or money out is
/// below zero (more refunded than spent).
int? keptPercentOf({required int inMinor, required int outMinor}) {
  if (inMinor <= 0 || outMinor < 0) return null;
  return ((inMinor - outMinor) * 100 / inMinor).round().clamp(0, 100);
}

class _Tally {
  _Tally(this.generic);

  final String generic;
  var count = 0;
  var amountMinor = 0;

  void add(int minor) {
    count++;
    amountMinor += minor;
  }
}

({int charges, int fuliza}) _feesOf(LedgerEntry e, FulizaLedger fuliza) {
  var charges = feeOf(e) + (e.exchangeCostMinor ?? 0);
  var fulizaFee = 0;
  if (e.kind == TransactionKind.fulizaDraw) {
    fulizaFee += charges - (e.exchangeCostMinor ?? 0);
    charges = e.exchangeCostMinor ?? 0;
  }
  switch (roleOf(e)) {
    case LedgerRole.fee:
      charges += e.amountMinor;
    case LedgerRole.debtRepayment:
      fulizaFee += fuliza.feeOf(e);
    case _:
      break;
  }
  return (charges: charges, fuliza: fulizaFee);
}

List<YearPayee> _top(Map<String, _Tally> tallies) {
  final list = tallies.entries.toList()
    ..sort((a, b) {
      final by = b.value.amountMinor.compareTo(a.value.amountMinor);
      return by != 0 ? by : a.key.compareTo(b.key);
    });
  return [
    for (final MapEntry(:key, :value) in list.take(5))
      (
        name: key,
        generic: value.generic,
        count: value.count,
        amountMinor: value.amountMinor,
      ),
  ];
}

String _personWord(LeakType type, bool family) => family
    ? 'a family member'
    : type == LeakType.friends
    ? 'a friend'
    : 'someone close';

String _placeWord(String? categoryKey) => switch (categoryKey) {
  'groceries' => 'a supermarket',
  'eating_out' => 'a restaurant',
  'fuel' => 'a petrol station',
  'transport' => 'a ride',
  'rent' => 'the landlord',
  'utilities' => 'a utility',
  'airtime_data' => 'a network',
  'school_fees' => 'a school',
  'snacks' => 'a kiosk',
  'shopping' => 'a shop',
  'health' => 'a clinic',
  _ => 'a favourite spot',
};

({int days, int run, CalendarDate? start}) _quietDays(
  Map<CalendarDate, int> byDay,
  CalendarDate from,
  CalendarDate to,
) {
  var days = 0, run = 0, best = 0;
  CalendarDate? start, bestStart;
  for (var d = from; d.isBefore(to); d = d.addDays(1)) {
    if ((byDay[d] ?? 0) > 0) {
      run = 0;
      continue;
    }
    days++;
    if (run == 0) start = d;
    run++;
    if (run > best) {
      best = run;
      bestStart = start;
    }
  }
  return (days: days, run: best, start: bestStart);
}

/// Paydays are each month's biggest inflow, when it is at least 40% of
/// the month's. Pay lasted until spending since payday passed it.
int? _daysLasted(
  List<LedgerEntry> incomes,
  Map<CalendarDate, int> byDay,
  CalendarDate to,
) {
  final byMonth = <YearMonth, List<LedgerEntry>>{};
  for (final e in incomes) {
    byMonth.putIfAbsent(e.date.yearMonth, () => []).add(e);
  }
  final paydays = <LedgerEntry>[];
  for (final list in byMonth.values) {
    final total = list.fold(0, (s, e) => s + ledgerInOf(e));
    final top = list.reduce((a, b) => b.amountMinor > a.amountMinor ? b : a);
    if (top.amountMinor * 10 >= total * 4) paydays.add(top);
  }
  paydays.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
  if (paydays.length < 2) return null;
  var sum = 0;
  for (var i = 0; i + 1 < paydays.length; i++) {
    final start = paydays[i].date;
    final end = paydays[i + 1].date;
    var spent = 0, days = start.daysUntil(end);
    for (var d = start; d.isBefore(end); d = d.addDays(1)) {
      spent += byDay[d] ?? 0;
      if (spent >= paydays[i].amountMinor) {
        days = start.daysUntil(d) + 1;
        break;
      }
    }
    sum += days;
  }
  return (sum / (paydays.length - 1)).round();
}

double? _spread(List<int> months) {
  if (months.length < 3) return null;
  final mean = months.reduce((a, b) => a + b) / months.length;
  if (mean <= 0) return null;
  var squares = 0.0;
  for (final m in months) {
    squares += (m - mean) * (m - mean);
  }
  return math.sqrt(squares / months.length) / mean;
}
