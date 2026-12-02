import '../../../domain/insights/insights_filter.dart';
import '../../../domain/insights/spending_charts.dart';
import '../../../domain/time/calendar.dart';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// The month's full name, such as "October".
String monthName(YearMonth month) => _months[month.month - 1];

/// The month's three-letter name, such as "Oct".
String shortMonthName(YearMonth month) => monthName(month).substring(0, 3);

/// A Nairobi date such as "26 October 2026".
String longDate(CalendarDate date) =>
    '${date.day} ${_months[date.month - 1]} ${date.year}';

/// How Insights names the time shown and the time it is compared with.
typedef TimeNames = ({String current, String previous});

/// Names for [time] around [today], such as `This month` and `last month`,
/// or `November` and `October`.
TimeNames timeNames(InsightsTime time, CalendarDate today) {
  final w = time.window(today);
  final p = time.previous(w);
  String month(YearMonth m) =>
      m.year == today.year ? monthName(m) : '${monthName(m)} ${m.year}';
  String days(ChartWindow x) {
    final last = x.end.addDays(-1);
    return x.start.month == last.month
        ? '${x.start.day}–${last.day} ${shortMonthName(last.yearMonth)}'
        : '${x.start.day} ${shortMonthName(x.start.yearMonth)} – '
              '${last.day} ${shortMonthName(last.yearMonth)}';
  }

  return switch (time.kind) {
    InsightsTimeKind.thisWeek => (current: 'This week', previous: 'last week'),
    InsightsTimeKind.thisMonth => (
      current: 'This month',
      previous: 'last month',
    ),
    InsightsTimeKind.thisYear => (current: 'This year', previous: 'last year'),
    InsightsTimeKind.lastMonth || InsightsTimeKind.month => (
      current: month(w.start.yearMonth),
      previous: month(p.start.yearMonth),
    ),
    InsightsTimeKind.last3Months => (
      current:
          '${shortMonthName(w.start.yearMonth)} – '
          '${shortMonthName(w.end.addDays(-1).yearMonth)}',
      previous: 'the 3 months before',
    ),
    InsightsTimeKind.custom => (
      current: days(w),
      previous: 'the ${w.days} days before',
    ),
  };
}

/// The month title's label: `Nov 2026`, `This month`, `Aug – Oct 2026`,
/// `10–24 Nov`.
String timeChipLabel(InsightsTime time, CalendarDate today) =>
    switch (time.kind) {
      InsightsTimeKind.month || InsightsTimeKind.lastMonth => () {
        final m = time.window(today).start.yearMonth;
        return '${shortMonthName(m)} ${m.year}';
      }(),
      InsightsTimeKind.last3Months =>
        '${timeNames(time, today).current} '
            '${time.window(today).end.addDays(-1).year}',
      _ => timeNames(time, today).current,
    };
