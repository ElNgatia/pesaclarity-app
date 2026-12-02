import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/habits/no_spend_days.dart';
import '../../../domain/habits/week_check_in.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/format/date_labels.dart';

/// The words of no-spend days and the weekly check-in.
abstract final class HabitsText {
  static const checkInTitle = 'Your week in three lines';
  static const checkInReady = 'Weekly check-in · ready';
  static const weekTitle = 'Your week';
  static const whatChanged = 'What changed';
  static const wentWell = 'One thing that went well';
  static const nextWeek = 'For next week';
  static const workedOut =
      'Worked out on this phone from your Insights. Nothing is sent anywhere.';
  static const seeInsights = 'See Insights';

  static const today = 'Today';

  static const habits = 'Habits';
  static const noSpendSetting = 'Days within your daily amount on Home';
  static const noSpendSettingDetail = 'A plain count under Safe to spend';

  // Small cash.
  static const smallCashSetting = "Small cash that doesn't count";
  static const smallCashCustom = 'Custom…';
  static const smallCashEnter = 'Small cash under';
  static const smallCashWhole = 'Enter a whole amount, such as 150.';
  static const save = 'Save';
  static const cancel = 'Cancel';

  /// `KES 100`, or `Off` for 0.
  static String smallCashLabel(int minor) =>
      minor <= 0 ? 'Off' : formatMoney(Money(minor));

  /// `Cash under KES 100 won't break your streak`.
  static String smallCashDetail(int minor) => minor <= 0
      ? 'All cash counts as spending'
      : "Cash under ${formatMoney(Money(minor))} won't break your streak";
  static const checkInSetting = 'Weekly check-in';
  static const checkInSettingDetail = 'Three lines on your week, on Home';
  static const notifyMe = 'Notify me';
  static const notifyNeedsReminders = 'Shows while Reminders is on';
  static const settingsFooter =
      'Turning one off hides it from Home. Nothing else changes.';

  /// `2 days`.
  static String days(int count) => '$count ${count == 1 ? 'day' : 'days'}';

  /// `No-spend days in Nov`.
  static String monthCount(YearMonth month) =>
      'No-spend days in ${monthName(month).substring(0, 3)}';

  // Days within the daily amount.
  static const withinTitle = 'Within your daily amount';
  static const withinExplained =
      "A day counts when spending stays at or under that day's daily amount.";
  static const withinUnder = 'days in a row within your daily amount';
  static const startRun = 'today can start a run';
  static const runNow = 'Run now';
  static const longestRun = 'Longest run';
  static const thisWeek = 'This week';
  static const lastWeek = 'Last week';
  static const noSpendThisMonth = 'No-spend days this month';
  static const noSpendDetail = 'Days with no spending at all';
  static const withinFooter =
      'Moves between your own accounts, Fuliza, lending and hidden rows do '
      'not count as spending. Today counts once it ends.';
  static const done = 'Done';

  /// `4 days within your daily amount`, after the flame.
  static String withinLine(int run) => '${days(run)} within your daily amount';

  /// `18 of 30 this month`, or `18 of 30 days in November` for the month
  /// before.
  static String withinOf(
    int within,
    int judged,
    YearMonth month, {
    required bool thisMonth,
  }) => thisMonth
      ? '$within of $judged this month'
      : '$within of $judged days in ${monthName(month)}';

  /// What a screen reader says for the run, never the emoji's name.
  static String withinSpoken(int run) => run == 0
      ? 'No run within your daily amount yet'
      : '$run-day streak within your daily amount';

  /// `Days within in Nov`.
  static String daysWithinIn(YearMonth month) =>
      'Days within in ${monthName(month).substring(0, 3)}';

  /// `18 of 30`.
  static String ofJudged(int within, int judged) => '$within of $judged';

  /// `Your 4-day run ended on Wednesday`.
  static String runEnded(int length, CalendarDate on) =>
      'Your $length-day run ended on ${weekdayName(on)}';

  /// `Some days cost more. Longest this month: 6 days.`
  static String runEndedDetail(int longest) =>
      'Some days cost more. Longest this month: ${days(longest)}.';

  // Freezes.
  static const freezes = 'Freezes';
  static const freezesDetail = 'One for every 7 days within · hold up to 2';

  /// `❄️ 1 freeze`.
  static String freezesShort(int count) =>
      '❄️ $count ${count == 1 ? 'freeze' : 'freezes'}';

  /// `❄️ 1 freeze · hold up to 2`.
  static String freezesHeld(int count) =>
      '${freezesShort(count)} · hold up to 2';

  /// `1 freeze held. You can hold 2.`
  static String freezesSpoken(int count) =>
      '$count ${count == 1 ? 'freeze' : 'freezes'} held. You can hold 2.';

  /// [text] with the snowflake read as words.
  static String spokenFreezes(String text) =>
      text.replaceAllMapped(RegExp(r'❄️ (\d+) (freezes?)'), (m) {
        return '${m[1]} ${m[2]} held';
      });

  /// `❄️ A freeze kept your 9-day run going.`
  static String freezeKept(int run) =>
      '❄️ A freeze kept your $run-day run going.';

  /// Under the run the morning after a freeze was used.
  static String freezeUsedDetail(String day, String over) =>
      '$day went over by $over. A freeze kept your run going; the day '
      'still counts as over.';

  /// `7 days within your daily amount`.
  static String milestone(int run) => '$run days within your daily amount';

  /// The line under a milestone.
  static String milestoneDetail(int run) => switch (run) {
    7 => 'A full week at or under your daily amount.',
    30 => 'A month of days at or under your daily amount.',
    _ => '$run days in a row. Your longest yet.',
  };

  /// `Mon 16 to Sun 22 Nov`.
  static String weekRange(CalendarDate start, CalendarDate end) {
    final from = start.month == end.month
        ? '${_day3(start)} ${start.day}'
        : '${_day3(start)} ${shortDate(start)}';
    return '$from to ${_day3(end)} ${shortDate(end)}';
  }

  static String _day3(CalendarDate date) => weekdayName(date).substring(0, 3);

  /// Why a no-spend day with money out still counts, such as `Friday had a
  /// KPLC bill and a move to Chumz. Neither breaks a no-spend day.`
  /// [smallCashMinor] is the small cash setting.
  static String leftOutNote(
    DaySpend day, {
    int smallCashMinor = defaultSmallCashMinor,
  }) {
    final parts = <String>{
      for (final item in day.leftOut)
        switch (item.kind) {
          LeftOutKind.bill =>
            item.name == null ? 'a bill' : 'a ${item.name} bill',
          LeftOutKind.move =>
            item.name == null
                ? 'a move between your accounts'
                : 'a move to ${item.name}',
          LeftOutKind.saving =>
            item.name == null
                ? 'money put into savings'
                : 'money put into ${item.name}',
          LeftOutKind.smallCash =>
            'cash under ${formatMoney(Money(smallCashMinor))}',
        },
    }.toList();
    final listed = parts.length == 1
        ? parts.single
        : '${parts.take(parts.length - 1).join(', ')} and ${parts.last}';
    final ending = switch (parts.length) {
      1 => 'It does not break a no-spend day.',
      2 => 'Neither breaks a no-spend day.',
      _ => 'None of them breaks a no-spend day.',
    };
    return '${weekdayName(day.date)} had $listed. $ending';
  }

  /// What changed on last week, such as `You spent 4,100 less than last
  /// week, most of it on eating out.`
  static String changed(
    WeekCheckIn week,
    String Function(int minor) money,
    Map<int, String> categories,
  ) {
    if (week.spentMinor == 0 && week.lastWeekMinor == 0) {
      return 'No spending this week or the same days of last week.';
    }
    if (week.aboutTheSame) return 'You spent about the same as last week.';
    final change = week.changeMinor;
    final where = _category(week.mostChanged?.categoryId, categories);
    return 'You spent ${money(change.abs())} '
        '${change < 0 ? 'less' : 'more'} than last week'
        '${where == null ? '.' : ', most of it on $where.'}';
  }

  /// One thing that went well, such as `Three no-spend days, the most this
  /// month.`
  static String wentWellLine(
    WeekCheckIn week,
    String Function(int minor) money,
    Map<int, String> categories,
  ) {
    final count = week.noSpendDays;
    if (count > 0) {
      final days = '${_number(count)} no-spend ${count == 1 ? 'day' : 'days'}';
      return week.noSpendBestThisMonth && count > 1
          ? '$days, the most this month.'
          : '$days.';
    }
    if (week.mostDown case final down?) {
      if (_category(down.categoryId, categories) case final name?) {
        return '${_capital(name)} came down by '
            '${money(-down.changeMinor)} on last week.';
      }
    }
    if (!week.aboutTheSame && week.changeMinor < 0) {
      return 'You spent less than last week.';
    }
    return 'Your records are up to date for the week.';
  }

  /// One suggestion for next week, such as `Transport is 1,900 above its
  /// usual week. Try keeping it to 1,500.`
  static String nextWeekLine(
    WeekCheckIn week,
    String Function(int minor) money,
    Map<int, String> categories,
  ) {
    final above = week.aboveUsual;
    final name = _category(above?.categoryId, categories);
    if (above == null || name == null) {
      return 'Nothing is far above its usual week. Keep the same pace.';
    }
    // The usual week, to the nearest hundred.
    final usual = (week.usualMinor + 5000) ~/ 10000 * 10000;
    return '${_capital(name)} is ${money(above.changeMinor)} above its usual '
        'week. Try keeping it to ${money(usual)}.';
  }

  /// A category's name as it reads mid-sentence: `eating out`, but `KPLC`.
  static String? _category(int? id, Map<int, String> names) {
    final name = id == null ? null : names[id];
    if (name == null || name.isEmpty) return null;
    final rest = name.substring(1);
    return rest == rest.toLowerCase() ? name[0].toLowerCase() + rest : name;
  }

  static String _capital(String text) =>
      text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);

  static String _number(int n) => switch (n) {
    1 => 'One',
    2 => 'Two',
    3 => 'Three',
    4 => 'Four',
    5 => 'Five',
    6 => 'Six',
    7 => 'Seven',
    _ => '$n',
  };
}
