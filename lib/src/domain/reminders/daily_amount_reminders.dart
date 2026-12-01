import '../../core/money/money.dart';
import '../../core/money/money_format.dart';
import '../time/calendar.dart';
import 'reminder_schedule.dart';

/// The runs that bring a milestone notification.
const reminderMilestones = [7, 14, 30, 100];

/// What a lock screen shows in place of an amount.
const privateDailyAmountText = "Open Pesa Clarity to see today's amount";

/// Reminders about the daily amount: each off until the person turns it
/// on in Settings › Reminders, each with its own switch and time.
class DailyAmountReminders {
  const DailyAmountReminders({
    this.morning = false,
    this.morningMinute = 7 * 60 + 30,
    this.evening = false,
    this.eveningMinute = 19 * 60,
    this.everyEvening = false,
    this.milestones = false,
    this.quietFrom = 21 * 60,
    this.quietTo = 7 * 60,
    this.amountsOnLockScreen = false,
  });

  factory DailyAmountReminders.fromJson(Object? json) {
    if (json is! Map<String, Object?>) return const DailyAmountReminders();
    const d = DailyAmountReminders();
    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key]! as bool : fallback;
    int minute(String key, int fallback) {
      final value = json[key];
      return value is int && value >= 0 && value < 24 * 60 ? value : fallback;
    }

    return DailyAmountReminders(
      morning: flag('morning', d.morning),
      morningMinute: minute('morningMinute', d.morningMinute),
      evening: flag('evening', d.evening),
      eveningMinute: minute('eveningMinute', d.eveningMinute),
      everyEvening: flag('everyEvening', d.everyEvening),
      milestones: flag('milestones', d.milestones),
      quietFrom: minute('quietFrom', d.quietFrom),
      quietTo: minute('quietTo', d.quietTo),
      amountsOnLockScreen: flag('amountsOnLockScreen', d.amountsOnLockScreen),
    );
  }

  /// "Today's amount: KES 1,250", each morning at [morningMinute].
  final bool morning;
  final int morningMinute;

  /// In the evening at [eveningMinute], only on days near or over the
  /// amount.
  final bool evening;
  final int eveningMinute;

  /// The evening reminder on days that are fine too.
  final bool everyEvening;

  /// "7 days within your daily amount 🔥" at 7, 14, 30 and 100 days.
  final bool milestones;

  /// Quiet hours, in minutes after midnight: nothing shows from
  /// [quietFrom] to [quietTo].
  final int quietFrom;
  final int quietTo;

  /// Whether the text says amounts. Off, it says [privateDailyAmountText].
  final bool amountsOnLockScreen;

  bool get anyOn => morning || evening || everyEvening || milestones;

  /// Whether [minuteOfDay] falls in quiet hours.
  bool isQuiet(int minuteOfDay) => quietFrom <= quietTo
      ? minuteOfDay >= quietFrom && minuteOfDay < quietTo
      : minuteOfDay >= quietFrom || minuteOfDay < quietTo;

  DailyAmountReminders copyWith({
    bool? morning,
    int? morningMinute,
    bool? evening,
    int? eveningMinute,
    bool? everyEvening,
    bool? milestones,
    int? quietFrom,
    int? quietTo,
    bool? amountsOnLockScreen,
  }) => DailyAmountReminders(
    morning: morning ?? this.morning,
    morningMinute: morningMinute ?? this.morningMinute,
    evening: evening ?? this.evening,
    eveningMinute: eveningMinute ?? this.eveningMinute,
    everyEvening: everyEvening ?? this.everyEvening,
    milestones: milestones ?? this.milestones,
    quietFrom: quietFrom ?? this.quietFrom,
    quietTo: quietTo ?? this.quietTo,
    amountsOnLockScreen: amountsOnLockScreen ?? this.amountsOnLockScreen,
  );

  Map<String, Object?> toJson() => {
    'morning': morning,
    'morningMinute': morningMinute,
    'evening': evening,
    'eveningMinute': eveningMinute,
    'everyEvening': everyEvening,
    'milestones': milestones,
    'quietFrom': quietFrom,
    'quietTo': quietTo,
    'amountsOnLockScreen': amountsOnLockScreen,
  };

  @override
  bool operator ==(Object other) =>
      other is DailyAmountReminders &&
      other.morning == morning &&
      other.morningMinute == morningMinute &&
      other.evening == evening &&
      other.eveningMinute == eveningMinute &&
      other.everyEvening == everyEvening &&
      other.milestones == milestones &&
      other.quietFrom == quietFrom &&
      other.quietTo == quietTo &&
      other.amountsOnLockScreen == amountsOnLockScreen;

  @override
  int get hashCode => Object.hash(
    morning,
    morningMinute,
    evening,
    eveningMinute,
    everyEvening,
    milestones,
    quietFrom,
    quietTo,
    amountsOnLockScreen,
  );
}

/// Ids of the daily amount reminders, apart from the rest.
const dailyAmountReminderId = (1 << 30) + 200000;

/// Left under this share of the day's amount, in percent, is "near".
const nearPercent = 25;

/// Works out the daily amount reminders from [now]: the morning one for
/// the next [days] days (only today's knows its amount), the evening one
/// today when it helps, and a milestone when the run has just reached
/// one. Nothing is placed in quiet hours. [milestoneAt] is when today's
/// milestone was placed, if it was: it keeps that time, and once it has
/// passed the milestone is not sent again.
List<Reminder> dailyAmountReminders({
  required DailyAmountReminders settings,
  required DateTime now,
  int? dailyMinor,
  int spentTodayMinor = 0,
  int runNow = 0,
  int freezesHeld = 0,
  DateTime? milestoneAt,
  int days = 7,
}) {
  final today = CalendarDate.local(now);
  final out = <Reminder>[];
  var id = dailyAmountReminderId;
  String money(int minor) => formatMoney(Money(minor));
  DateTime at(CalendarDate day, int minute) =>
      day.startInstant.add(Duration(minutes: minute));
  void add(ReminderKind kind, DateTime when, String title, String body) {
    final local = CalendarDate.local(when);
    final minute = when.difference(local.startInstant).inMinutes;
    if (!when.isAfter(now) || settings.isQuiet(minute)) return;
    out.add(
      Reminder(
        id: id++,
        kind: kind,
        at: when.toUtc(),
        title: title,
        body: body,
      ),
    );
  }

  final private = !settings.amountsOnLockScreen;
  if (settings.morning) {
    for (var i = 0; i < days; i++) {
      final day = today.addDays(i);
      add(
        ReminderKind.dailyAmount,
        at(day, settings.morningMinute),
        'Your daily amount',
        private || i > 0 || dailyMinor == null
            ? privateDailyAmountText
            : "Today's amount: ${money(dailyMinor)}",
      );
    }
  }

  if ((settings.evening || settings.everyEvening) && dailyMinor != null) {
    final left = dailyMinor - spentTodayMinor;
    final near = left * 100 < dailyMinor * nearPercent;
    if (near || settings.everyEvening) {
      final String body;
      if (private) {
        body = privateDailyAmountText;
      } else if (left >= 0) {
        body = "${money(left)} left of today's amount";
      } else {
        body =
            'Today is over by ${money(-left)}.'
            '${freezesHeld > 0 && runNow > 0 ? ' A freeze will keep your run.' : ''}';
      }
      add(
        ReminderKind.dailyAmount,
        at(today, settings.eveningMinute),
        'Your daily amount',
        body,
      );
    }
  }

  if (settings.milestones && reminderMilestones.contains(runNow)) {
    final morning = at(today, settings.morningMinute);
    final soon = now.add(const Duration(minutes: 1));
    final placed =
        milestoneAt != null && CalendarDate.local(milestoneAt) == today
        ? milestoneAt
        : null;
    add(
      ReminderKind.dailyAmountMilestone,
      placed ?? (morning.isAfter(soon) ? morning : soon),
      'Pesa Clarity',
      '$runNow days within your daily amount 🔥',
    );
  }
  return out;
}
