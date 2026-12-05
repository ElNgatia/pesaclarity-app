import '../hours/hours.dart';
import '../ledger/ledger_entry.dart';
import '../ledger/ledger_role.dart';
import '../time/calendar.dart';
import 'year_figures.dart';

/// The cards of "Your year", in the order they play.
enum WrapCard {
  intro,
  quiz,
  moneyIn,
  moneyType,
  places,
  person,
  rhythm,
  leaks,
  glowUp,
  business,
  share,
}

/// The year "Your year" is about on [today], or null outside the time it
/// shows: December for this year, January for the year before.
int? wrapYearOn(CalendarDate today) => switch (today.month) {
  12 => today.year,
  1 => today.year - 1,
  _ => null,
};

/// Whether "Your year" opens by itself on [today]: in December, once a
/// year, when the year has transactions.
bool wrapOpensItself(
  CalendarDate today, {
  required Set<int> seenYears,
  required bool hasTransactions,
}) => today.month == 12 && hasTransactions && !seenYears.contains(today.year);

/// An invoice as the business card counts it.
typedef WrapInvoice = ({
  CalendarDate issuedOn,
  CalendarDate? dueOn,
  int amountMinor,
  String currency,

  /// The day it was paid in full; null while it is not.
  CalendarDate? paidOn,
});

/// A business space's year: the days and hours worked, what was invoiced,
/// and profit against the year before.
class BusinessYear {
  const BusinessYear({
    required this.name,
    required this.daysWorked,
    required this.minutes,
    required this.clients,
    required this.busiestProject,
    required this.busiestMinutes,
    required this.invoiced,
    required this.invoices,
    required this.paidOnTime,
    required this.profitMinor,
    required this.profitBeforeMinor,
  });

  /// [name]'s year from [hours], [invoices] and [entries], over the days
  /// from [from] up to [to], against the same days a year before.
  factory BusinessYear.of(
    String name, {
    required Iterable<HourEntry> hours,
    required Iterable<WrapInvoice> invoices,
    required Iterable<LedgerEntry> entries,
    required CalendarDate from,
    required CalendarDate to,
    required bool compare,
  }) {
    bool inYear(CalendarDate d) => !d.isBefore(from) && d.isBefore(to);
    final days = <CalendarDate>{};
    final clients = <String>{};
    final projects = <String, int>{};
    var minutes = 0;
    for (final h in hours) {
      if (!inYear(h.day) || h.minutes <= 0) continue;
      days.add(h.day);
      clients.add(h.client);
      minutes += h.minutes;
      final project = h.project ?? h.client;
      projects[project] = (projects[project] ?? 0) + h.minutes;
    }
    final invoiced = <String, int>{};
    var count = 0, onTime = 0;
    for (final i in invoices) {
      if (!inYear(i.issuedOn)) continue;
      count++;
      invoiced[i.currency] = (invoiced[i.currency] ?? 0) + i.amountMinor;
      final due = i.dueOn ?? i.issuedOn.addDays(30);
      if (i.paidOn case final paid? when !paid.isAfter(due)) onTime++;
    }
    final busiest = projects.entries.fold<MapEntry<String, int>?>(
      null,
      (best, e) => best == null || e.value > best.value ? e : best,
    );
    final before = (
      CalendarDate(from.year - 1, from.month, from.day),
      CalendarDate(to.year - 1, to.month, to.day),
    );
    int profit(CalendarDate a, CalendarDate b) {
      var sum = 0;
      for (final e in entries) {
        if (e.date.isBefore(a) || !e.date.isBefore(b)) continue;
        sum += incomeOf(e) - spendingOf(e) - feeOf(e);
      }
      return sum;
    }

    return BusinessYear(
      name: name,
      daysWorked: days.length,
      minutes: minutes,
      clients: clients.length,
      busiestProject: busiest?.key,
      busiestMinutes: busiest?.value ?? 0,
      invoiced: invoiced,
      invoices: count,
      paidOnTime: onTime,
      profitMinor: profit(from, to),
      profitBeforeMinor: compare ? profit(before.$1, before.$2) : null,
    );
  }

  final String name;
  final int daysWorked;
  final int minutes;
  final int clients;
  final String? busiestProject;
  final int busiestMinutes;

  /// Invoiced, by currency.
  final Map<String, int> invoiced;
  final int invoices;
  final int paidOnTime;
  final int profitMinor;
  final int? profitBeforeMinor;

  /// Whether there is anything to say.
  bool get hasNews => daysWorked > 0 || invoices > 0 || profitMinor != 0;

  /// Profit's change on the year before in whole percent; null with
  /// nothing to compare.
  int? get profitChangePercent => percentChange(profitBeforeMinor, profitMinor);
}

/// [now] against [before] in whole percent; null when [before] is null or
/// not above zero.
int? percentChange(int? before, int now) => before == null || before <= 0
    ? null
    : ((now - before) * 100 / before).round();

/// Something everyday the small leaks would have paid for.
typedef Everyday = ({int count, String what});

/// [minor] shillings as months of home internet (3,000 a month) or, under
/// that, plates of chips (150 each).
Everyday everydayOf(int minor) {
  const internet = 300000, chips = 15000;
  if (minor >= internet) {
    return (count: minor ~/ internet, what: 'months of home internet');
  }
  return (count: minor ~/ chips, what: 'plates of chips');
}

/// "Your year": the person's year from January 1 to today (or the whole
/// year in January), against the same days the year before when there were
/// any, and their business spaces' years.
class YearReview {
  const YearReview({
    required this.year,
    required this.now,
    required this.before,
    required this.businesses,
    required this.monthsOfData,
    this.name,
  });

  /// [year] from [personal], which should reach back to December two
  /// years before so last year compares and Fuliza finds its draws.
  /// [businessInMinor] is what business spaces brought in over the year
  /// and over the same days the year before.
  factory YearReview.of(
    Iterable<LedgerEntry> personal, {
    required int year,
    required CalendarDate today,
    Map<int, String> categoryKeys = const {},
    List<BusinessYear> businesses = const [],
    ({int now, int before}) businessInMinor = (now: 0, before: 0),
    String? name,
  }) {
    final entries = personal.toList();
    final from = CalendarDate(year, 1, 1);
    final end = CalendarDate(year + 1, 1, 1);
    final to = today.isBefore(end) ? today.addDays(1) : end;
    final now = YearFigures.of(
      entries,
      from: from,
      to: to,
      businessInMinor: businessInMinor.now,
      categoryKeys: categoryKeys,
    );
    final hadLastYear = entries.any((e) => e.date.isBefore(from));
    final months = {
      for (final e in entries)
        if (!e.date.isBefore(from) && e.date.isBefore(to)) e.date.month,
    };
    return YearReview(
      year: year,
      name: name,
      monthsOfData: months.length,
      businesses: [
        for (final b in businesses)
          if (b.hasNews) b,
      ],
      now: now,
      before: hadLastYear
          ? YearFigures.of(
              entries,
              from: CalendarDate(year - 1, 1, 1),
              to: CalendarDate(to.year - 1, to.month, to.day),
              businessInMinor: businessInMinor.before,
              categoryKeys: categoryKeys,
            )
          : null,
    );
  }

  final int year;
  final String? name;
  final YearFigures now;

  /// The same days a year before; null in the person's first year.
  final YearFigures? before;
  final List<BusinessYear> businesses;

  /// Months of [year] with any transaction.
  final int monthsOfData;

  /// Under three months of data: the title says "so far".
  bool get soFar => monthsOfData < 3;

  bool get isEmpty => now.transactions == 0;

  /// The cards worth showing: those with nothing to say are left out.
  List<WrapCard> get cards => [
    WrapCard.intro,
    if (now.quizMonths != null) WrapCard.quiz,
    if (now.inMinor > 0) WrapCard.moneyIn,
    if (now.outMinor > 0) WrapCard.moneyType,
    if (now.places.isNotEmpty) WrapCard.places,
    if (now.people.isNotEmpty) WrapCard.person,
    if (now.topWeekday != null) WrapCard.rhythm,
    if (now.leaksMinor > 0) WrapCard.leaks,
    if (now.fulizaDraws > 0 || now.noSpendDays > 0) WrapCard.glowUp,
    if (businesses.isNotEmpty) WrapCard.business,
    WrapCard.share,
  ];

  /// Money in against the year before, in whole percent.
  int? get inChangePercent => percentChange(before?.inMinor, now.inMinor);

  /// The small leaks against the year before, in whole percent.
  int? get leaksChangePercent =>
      percentChange(before?.leaksMinor, now.leaksMinor);
}
