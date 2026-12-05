import '../tax/tax_pack.dart';
import '../time/calendar.dart';
import 'hours.dart';

/// How a contract prices its time.
enum ContractPricing {
  byDay('The day'),
  byHour('The hour'),
  retainer('A monthly retainer');

  const ContractPricing(this.label);

  final String label;
}

/// How a day with fewer hours than a full day bills, for a contract paid
/// by the day.
enum PartDay {
  exactHours('Part days bill by the hour'),
  halfDay('Part days bill as half or full days'),
  fullDay('Any hours bill as a full day');

  const PartDay(this.label);

  final String label;
}

/// What a retainer does with the hours a month does not use.
enum Rollover {
  none("Unused hours don't roll over"),
  nextMonth('Unused hours roll over to next month');

  const Rollover(this.label);

  final String label;
}

/// When a contract's invoices fall due to be made.
enum InvoiceEvery {
  monthEnd('Month end');

  const InvoiceEvery(this.label);

  final String label;
}

/// One piece of work under a contract, such as a pipeline or a website.
/// Bills at the contract's rate unless it has its own.
class ContractProject {
  const ContractProject({
    required this.name,
    this.id,
    this.rateMinor,
    this.currency,
  });

  /// Null until kept.
  final int? id;
  final String name;

  /// Its own rate, in [currency]; null for the contract's.
  final int? rateMinor;
  final String? currency;
}

/// What a client agreed to pay for time: a rate by the day or the hour, in
/// any currency, invoiced at month end.
class Contract {
  const Contract({
    required this.client,
    required this.currency,
    required this.rateMinor,
    this.id,
    this.pricing = ContractPricing.byDay,
    this.hoursPerDay = 8,
    this.partDay = PartDay.exactHours,
    this.minDays,
    this.maxDays,
    this.withholdingRate,
    this.invoiceEvery = InvoiceEvery.monthEnd,
    this.dueDays = 15,
    this.payIntoAccountId,
    this.projects = const [],
    this.feeMinor = 0,
    this.includedMinutes = 0,
    this.rollover = Rollover.none,
    this.invoiceDay = 1,
  });

  /// Null until kept.
  final int? id;
  final String client;
  final String currency;
  final ContractPricing pricing;

  /// A day's or an hour's rate, as [pricing] says, in [currency]'s minor
  /// units.
  final int rateMinor;
  final int hoursPerDay;
  final PartDay partDay;

  /// The days a month the contract expects, when it says.
  final int? minDays;
  final int? maxDays;

  /// What the client keeps back and pays as tax; null when they do not.
  final BasisPoints? withholdingRate;
  final InvoiceEvery invoiceEvery;

  /// Days after the invoice that payment is due.
  final int dueDays;

  /// The account the client pays into, printed on the invoice.
  final int? payIntoAccountId;
  final List<ContractProject> projects;

  /// A retainer's fee a month, in [currency]'s minor units; its extra
  /// hours bill at [rateMinor] an hour.
  final int feeMinor;

  /// The hours a retainer's fee covers a month, as minutes.
  final int includedMinutes;
  final Rollover rollover;

  /// The day of the month a retainer's invoice is made, 1 to 28.
  final int invoiceDay;

  bool get isRetainer => pricing == ContractPricing.retainer;

  int get dayMinutes => hoursPerDay * 60;

  /// The rate an hour, rounded, for the hours screens.
  int get hourlyMinor => pricing != ContractPricing.byDay
      ? rateMinor
      : roundHalfUp(rateMinor, hoursPerDay);

  /// `20–22`, `20`, or null when the contract names no days.
  String? get daysText => switch ((minDays, maxDays)) {
    (null, null) => null,
    (final a?, null) => '$a',
    (null, final b?) => 'up to $b',
    (final a?, final b?) => a == b ? '$a' : '$a–$b',
  };
}

/// [a] / [b] for non-negative [a] and positive [b], halves rounded up.
int roundHalfUp(int a, int b) => (2 * a + b) ~/ (2 * b);

/// `6.375`, `7.25`, `4`: [minutes] as days of [dayMinutes], to three
/// places at most.
String daysText(int minutes, int dayMinutes) {
  final thousandths = roundHalfUp(minutes * 1000, dayMinutes);
  final whole = thousandths ~/ 1000;
  final part = thousandths % 1000;
  if (part == 0) return '$whole';
  return '$whole.${part.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '')}';
}

/// `17.6`: [minutes] as days of [dayMinutes], to one place.
String daysShort(int minutes, int dayMinutes) {
  final tenths = roundHalfUp(minutes * 10, dayMinutes);
  return tenths % 10 == 0
      ? '${tenths ~/ 10}'
      : '${tenths ~/ 10}.${tenths % 10}';
}

/// The minutes a day of [minutes] logged bills as, under [rule].
int billedDayMinutes(int minutes, int dayMinutes, PartDay rule) {
  int upTo(int step) => (minutes + step - 1) ~/ step * step;
  return switch (rule) {
    PartDay.exactHours => minutes,
    PartDay.halfDay => upTo(dayMinutes ~/ 2),
    PartDay.fullDay => upTo(dayMinutes),
  };
}

/// One project's line on a contract's bill.
class ContractLine {
  const ContractLine({
    required this.project,
    required this.minutes,
    required this.billedMinutes,
    required this.rateMinor,
    required this.amountMinor,
    required this.entryIds,
  });

  final ContractProject project;

  /// The hours logged.
  final int minutes;

  /// The time billed: [minutes] after the part-day rule.
  final int billedMinutes;
  final int rateMinor;
  final int amountMinor;
  final List<int> entryIds;
}

/// What a contract bills for a set of entries.
class ContractBill {
  const ContractBill({
    required this.contract,
    required this.lines,
    required this.withheldMinor,
    required this.currency,
  });

  final Contract contract;

  /// The one currency every line is in.
  final String currency;
  final List<ContractLine> lines;
  final int withheldMinor;

  int get totalMinor => lines.fold(0, (sum, l) => sum + l.amountMinor);
  int get minutes => lines.fold(0, (sum, l) => sum + l.minutes);
  int get billedMinutes => lines.fold(0, (sum, l) => sum + l.billedMinutes);

  /// What the business receives after withholding.
  int get netMinor => totalMinor - withheldMinor;
  List<int> get entryIds => [for (final l in lines) ...l.entryIds];

  /// Such as `6.375 days × 250` or `51 h × 30`, for [line], with [plain]
  /// formatting the rate.
  String detail(ContractLine line, String Function(int minor) plain) =>
      contract.pricing == ContractPricing.byDay
      ? '${daysText(line.billedMinutes, contract.dayMinutes)} days × '
            '${plain(line.rateMinor)}'
      : '${hoursText(line.minutes)} h × ${plain(line.rateMinor)}';
}

/// The currency [project] bills in under [contract]: its own, else the
/// contract's.
String projectCurrency(Contract contract, ContractProject project) =>
    project.currency ?? contract.currency;

/// The currencies [contract]'s projects bill in: the contract's first.
List<String> contractCurrencies(Contract contract) => {
  contract.currency,
  for (final p in contract.projects) projectCurrency(contract, p),
}.toList();

/// The bill for [entries] under [contract]: a line per project, in the
/// contract's order, for the billable entries of its projects in
/// [currency] (the contract's by default). An invoice is in one currency,
/// so projects in another bill on their own. Days are each day's hours over [Contract.hoursPerDay] after
/// the part-day rule; a part day shared by projects is shared by their
/// hours. Amounts are minor units, halves rounded up.
ContractBill billContract(
  Contract contract,
  Iterable<HourEntry> entries, {
  String? currency,
}) {
  final cur = currency ?? contract.currency;
  final projects = [
    for (final p in contract.projects)
      if (p.id != null && projectCurrency(contract, p) == cur) p,
  ];
  final ids = {for (final p in projects) p.id};
  final mine = [
    for (final e in entries)
      if (e.billable && ids.contains(e.projectId)) e,
  ];
  final byDay = <CalendarDate, List<HourEntry>>{};
  for (final e in mine) {
    byDay.putIfAbsent(e.day, () => []).add(e);
  }
  final billed = <int, int>{};
  for (final day in byDay.values) {
    final logged = day.fold(0, (sum, e) => sum + e.minutes);
    final dayBilled = billedDayMinutes(
      logged,
      contract.dayMinutes,
      contract.partDay,
    );
    for (final e in day) {
      billed[e.projectId!] =
          (billed[e.projectId!] ?? 0) +
          roundHalfUp(dayBilled * e.minutes, logged);
    }
  }
  final lines = <ContractLine>[];
  for (final p in projects) {
    final own = [
      for (final e in mine)
        if (e.projectId == p.id) e,
    ];
    if (own.isEmpty) continue;
    final minutes = own.fold(0, (sum, e) => sum + e.minutes);
    final rate = p.rateMinor ?? contract.rateMinor;
    final time = contract.pricing == ContractPricing.byDay
        ? billed[p.id]!
        : minutes;
    final per = contract.pricing == ContractPricing.byDay
        ? contract.dayMinutes
        : 60;
    lines.add(
      ContractLine(
        project: p,
        minutes: minutes,
        billedMinutes: billed[p.id]!,
        rateMinor: rate,
        amountMinor: roundHalfUp(time * rate, per),
        entryIds: [for (final e in own) e.id],
      ),
    );
  }
  final total = lines.fold(0, (sum, l) => sum + l.amountMinor);
  final rate = contract.withholdingRate;
  return ContractBill(
    contract: contract,
    currency: cur,
    lines: lines,
    withheldMinor: rate == null ? 0 : roundHalfUp(total * rate, 10000),
  );
}

/// The days of [month] that "Fill the month" fills, and the minutes each
/// gets: [contract]'s hours a day on empty weekdays, in order, until the
/// month holds [targetMinutes] (the contract's minimum days by default; a
/// last part day makes up an odd target). [logged] is each day's minutes
/// already on the contract; days with any are never touched. With no
/// target and no minimum, every empty weekday fills.
List<(CalendarDate, int)> daysToFill(
  Contract contract,
  YearMonth month,
  Map<CalendarDate, int> logged, {
  int? targetMinutes,
}) {
  final target =
      targetMinutes ??
      (contract.minDays == null
          ? null
          : contract.minDays! * contract.dayMinutes);
  var have = 0;
  for (final m in logged.values) {
    have += m;
  }
  final out = <(CalendarDate, int)>[];
  for (var d = month.firstDay; month.contains(d); d = d.addDays(1)) {
    if (target != null && have >= target) break;
    if (d.weekday > DateTime.friday || (logged[d] ?? 0) > 0) continue;
    final put = target == null
        ? contract.dayMinutes
        : (target - have).clamp(0, contract.dayMinutes).toInt();
    out.add((d, put));
    have += put;
  }
  return out;
}

/// The weekdays in [month]: the most days a fill can target.
int weekdaysIn(YearMonth month) {
  var n = 0;
  for (var d = month.firstDay; month.contains(d); d = d.addDays(1)) {
    if (d.weekday <= DateTime.friday) n++;
  }
  return n;
}

/// [number] with all but its first five and last four digits hidden:
/// `01802***4417`. Short numbers keep their last four.
String maskedNumber(String number) {
  final n = number.replaceAll(RegExp(r'\s'), '');
  if (n.length <= 9) {
    return n.length <= 4 ? n : '***${n.substring(n.length - 4)}';
  }
  return '${n.substring(0, 5)}***${n.substring(n.length - 4)}';
}

/// A retainer's month: the hours used against those the fee covers, and
/// what the month's invoice bills.
class RetainerBill {
  const RetainerBill({
    required this.contract,
    required this.usedMinutes,
    required this.carriedMinutes,
    required this.withheldMinor,
    required this.entryIds,
  });

  final Contract contract;

  /// The billable hours logged in the month, invoiced or not.
  final int usedMinutes;

  /// Unused hours brought from the month before.
  final int carriedMinutes;
  final int withheldMinor;

  /// The month's hours not on an invoice yet; they lock with it.
  final List<int> entryIds;

  int get feeMinor => contract.feeMinor;

  /// The hours the month covers: those included, and any carried.
  int get allowanceMinutes => contract.includedMinutes + carriedMinutes;

  /// The hours over [allowanceMinutes], billed at the contract's rate.
  int get overMinutes =>
      usedMinutes > allowanceMinutes ? usedMinutes - allowanceMinutes : 0;
  int get overageMinor => roundHalfUp(overMinutes * contract.rateMinor, 60);
  int get totalMinor => feeMinor + overageMinor;
  int get netMinor => totalMinor - withheldMinor;

  /// The hours left in the month, for the next to carry.
  int get unusedMinutes =>
      usedMinutes < allowanceMinutes ? allowanceMinutes - usedMinutes : 0;
}

/// The billable minutes of [entries] on [contract]'s projects.
int _retainerMinutes(Contract contract, Iterable<HourEntry> entries) {
  final ids = {for (final p in contract.projects) ?p.id};
  return entries
      .where((e) => e.billable && ids.contains(e.projectId))
      .fold(0, (sum, e) => sum + e.minutes);
}

/// The bill for a retainer's month of [entries]: the monthly fee, and the
/// hours over those included at the contract's rate an hour, in its one
/// currency, with its withholding. With [Rollover.nextMonth], the hours
/// [previous] (the month before) left unused add to this month's, for one
/// month only. Amounts are minor units, halves rounded up.
RetainerBill billRetainer(
  Contract contract,
  Iterable<HourEntry> entries, {
  Iterable<HourEntry> previous = const [],
}) {
  final used = _retainerMinutes(contract, entries);
  final before = _retainerMinutes(contract, previous);
  final carried =
      contract.rollover == Rollover.nextMonth &&
          before < contract.includedMinutes
      ? contract.includedMinutes - before
      : 0;
  final ids = {for (final p in contract.projects) ?p.id};
  final open = [
    for (final e in entries)
      if (e.billable && e.invoiceId == null && ids.contains(e.projectId)) e.id,
  ];
  final bill = RetainerBill(
    contract: contract,
    usedMinutes: used,
    carriedMinutes: carried,
    withheldMinor: 0,
    entryIds: open,
  );
  final rate = contract.withholdingRate;
  return rate == null
      ? bill
      : RetainerBill(
          contract: contract,
          usedMinutes: used,
          carriedMinutes: carried,
          withheldMinor: roundHalfUp(bill.totalMinor * rate, 10000),
          entryIds: open,
        );
}

/// The day of [month] a retainer invoicing on [day] makes its invoice:
/// [day], or the month's last when it is shorter.
CalendarDate invoiceDayIn(YearMonth month, int day) {
  final last = month.next.firstDay.addDays(-1).day;
  return CalendarDate(month.year, month.month, day > last ? last : day);
}

/// The next day on or after [today] that a retainer invoicing on [day]
/// makes its invoice.
CalendarDate nextInvoiceDay(CalendarDate today, int day) {
  final month = YearMonth(today.year, today.month);
  final here = invoiceDayIn(month, day);
  return here.isBefore(today) ? invoiceDayIn(month.next, day) : here;
}
