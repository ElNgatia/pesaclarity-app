import '../time/calendar.dart';

/// The runs that earn a milestone card, each shown once.
const withinMilestones = [7, 30, 100];

/// Days within that earn a freeze.
const freezeEveryDays = 7;

/// The most freezes held at once.
const maxFreezes = 2;

/// How far back days within the daily amount are worked out.
const withinLookBackDays = 120;

/// How one day went against its daily amount.
enum DayVerdict {
  /// At or under that day's amount.
  within,

  /// Over that day's amount.
  over,

  /// Not judged: today, a day to come, or a day with no amount kept
  /// (before this was kept, or when the amount was not worked out). It
  /// neither adds to a run nor ends one.
  none,
}

/// One day: what was spent and the amount it is judged against.
class WithinDay {
  const WithinDay({
    required this.date,
    required this.spentMinor,
    this.dailyMinor,
    this.verdict = DayVerdict.none,
    this.frozen = false,
  });

  final CalendarDate date;
  final int spentMinor;

  /// The day's own daily amount; null when none was kept.
  final int? dailyMinor;
  final DayVerdict verdict;

  /// A day over on which a freeze kept the run going. It still counts as
  /// over; only the run survives.
  final bool frozen;

  /// Over, and it ended the run.
  bool get breaks => isOver && !frozen;

  bool get isWithin => verdict == DayVerdict.within;
  bool get isOver => verdict == DayVerdict.over;
  bool get judged => verdict != DayVerdict.none;
}

/// Days within the daily amount: a day counts when what was spent that
/// day is at or under the daily amount kept for it. Today is never judged
/// until it ends, and nothing is estimated for days without a kept amount.
class WithinDailyAmount {
  const WithinDailyAmount({
    required this.today,
    required this.days,
    this.freezesHeld = 0,
  });

  /// Judges each day from [from] to the end of [today]'s week, with what
  /// was [spent] on it and its kept [amounts].
  factory WithinDailyAmount.of({
    required CalendarDate today,
    required CalendarDate from,
    required Map<CalendarDate, int> spent,
    required Map<CalendarDate, int> amounts,
  }) {
    final last = today.addDays(7 - today.weekday);
    final days = <WithinDay>[];
    for (var d = from; !d.isAfter(last); d = d.addDays(1)) {
      final amount = amounts[d];
      final spentMinor = spent[d] ?? 0;
      days.add(
        WithinDay(
          date: d,
          spentMinor: spentMinor,
          dailyMinor: amount,
          verdict: !d.isBefore(today) || amount == null
              ? DayVerdict.none
              : spentMinor <= amount
              ? DayVerdict.within
              : DayVerdict.over,
        ),
      );
    }
    // Freezes: one for every [freezeEveryDays] days within, holding at most
    // [maxFreezes], used by themselves on a day over while a run is on.
    var run = 0;
    var sinceEarned = 0;
    var freezes = 0;
    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      if (d.isWithin) {
        run++;
        if (++sinceEarned == freezeEveryDays) {
          sinceEarned = 0;
          if (freezes < maxFreezes) freezes++;
        }
      } else if (d.isOver) {
        if (run > 0 && freezes > 0) {
          freezes--;
          days[i] = WithinDay(
            date: d.date,
            spentMinor: d.spentMinor,
            dailyMinor: d.dailyMinor,
            verdict: d.verdict,
            frozen: true,
          );
        } else {
          run = 0;
          sinceEarned = 0;
        }
      }
    }
    return WithinDailyAmount(today: today, days: days, freezesHeld: freezes);
  }

  final CalendarDate today;

  /// Freezes held now, up to [maxFreezes].
  final int freezesHeld;

  /// The latest day a freeze kept the run going, with the run it kept;
  /// null when none was used since the run started.
  ({CalendarDate on, int run})? get latestFreeze {
    final past = _past.toList();
    for (var i = past.length - 1; i >= 0; i--) {
      if (past[i].breaks) return null;
      if (past[i].frozen) {
        var run = 0;
        for (final d in past.sublist(0, i).reversed) {
          if (d.breaks) break;
          if (d.isWithin) run++;
        }
        return (on: past[i].date, run: run);
      }
    }
    return null;
  }

  /// Oldest first, through the Sunday of this week.
  final List<WithinDay> days;

  Iterable<WithinDay> get _past => days.where((d) => d.date.isBefore(today));

  /// Whether any day has been judged yet.
  bool get hasHistory => _past.any((d) => d.judged);

  /// Days within in a row, up to yesterday.
  int get runNow {
    var count = 0;
    for (final d in _past.toList().reversed) {
      if (d.breaks) break;
      if (d.isWithin) count++;
    }
    return count;
  }

  /// The month whose count Home shows: this month once a day of it has
  /// been judged, else the month before (on the 1st, for example).
  YearMonth get shownMonth =>
      _past.any((d) => d.judged && today.yearMonth.contains(d.date))
      ? today.yearMonth
      : today.yearMonth.previous;

  List<WithinDay> _in(YearMonth month) => [
    for (final d in _past)
      if (month.contains(d.date)) d,
  ];

  /// Days within in [month].
  int withinIn(YearMonth month) => _in(month).where((d) => d.isWithin).length;

  /// Days judged in [month].
  int judgedIn(YearMonth month) => _in(month).where((d) => d.judged).length;

  /// The longest run of days within in [month].
  int longestIn(YearMonth month) {
    var longest = 0;
    var run = 0;
    for (final d in _in(month)) {
      if (d.breaks) run = 0;
      if (d.isWithin) run++;
      if (run > longest) longest = run;
    }
    return longest;
  }

  /// The run that the latest day over ended, when no run has started
  /// since: its length and the day it ended on. Null otherwise, or when
  /// that run was a single day.
  ({int length, CalendarDate on})? get endedRun {
    if (runNow > 0) return null;
    final past = _past.toList();
    final at = past.lastIndexWhere((d) => d.breaks);
    if (at < 0) return null;
    var length = 0;
    for (final d in past.sublist(0, at).reversed) {
      if (d.breaks) break;
      if (d.isWithin) length++;
    }
    return length < 2 ? null : (length: length, on: past[at].date);
  }

  /// The week from Monday to Sunday holding [day].
  List<WithinDay> weekOf(CalendarDate day) {
    final start = day.addDays(1 - day.weekday);
    return [
      for (final d in days)
        if (!d.date.isBefore(start) && d.date.isBefore(start.addDays(7))) d,
    ];
  }

  /// The highest milestone the run now has reached that is not in
  /// [shown]; null when there is none.
  int? milestoneToShow(Set<int> shown) {
    int? reached;
    for (final m in withinMilestones) {
      if (runNow >= m && !shown.contains(m)) reached = m;
    }
    return reached;
  }
}
