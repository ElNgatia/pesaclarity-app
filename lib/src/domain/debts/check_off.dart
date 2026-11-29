import '../time/calendar.dart';

/// The paydays of a check-off on [day] after [from] up to [today], oldest
/// first. A day past a month's end is its last day.
List<CalendarDate> checkOffDays({
  required int day,
  required CalendarDate from,
  required CalendarDate today,
}) {
  final days = <CalendarDate>[];
  var month = YearMonth(from.year, from.month);
  while (true) {
    final d = day > month.dayCount ? month.dayCount : (day < 1 ? 1 : day);
    final date = CalendarDate(month.year, month.month, d);
    if (date.isAfter(today)) break;
    if (date.isAfter(from)) days.add(date);
    month = month.next;
  }
  return days;
}

/// The next check-off payday on [day] after [today].
CalendarDate nextCheckOff(int day, CalendarDate today) {
  var month = YearMonth(today.year, today.month);
  while (true) {
    final d = day > month.dayCount ? month.dayCount : (day < 1 ? 1 : day);
    final date = CalendarDate(month.year, month.month, d);
    if (date.isAfter(today)) return date;
    month = month.next;
  }
}
