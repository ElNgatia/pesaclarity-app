import '../time/week_start.dart';
import 'no_spend_days.dart';

/// Profile › Habits: which habit cards Home shows, and when the Sunday
/// check-in notification comes.
class HabitSettings {
  const HabitSettings({
    this.noSpendOnHome = true,
    this.sundayCheckIn = true,
    this.notifyMinuteOfDay = defaultNotifyMinuteOfDay,
    this.smallCashMinor = defaultSmallCashMinor,
  });

  /// Reads what [toJson] wrote; missing or unknown values fall back to the
  /// defaults.
  factory HabitSettings.fromJson(Map<String, Object?>? json) {
    const defaults = HabitSettings();
    if (json == null) return defaults;
    bool flag(String key, bool fallback) =>
        json[key] is bool ? json[key]! as bool : fallback;
    final minute = json['notifyMinuteOfDay'];
    final smallCash = json['smallCashMinor'];
    return HabitSettings(
      noSpendOnHome: flag('noSpendOnHome', defaults.noSpendOnHome),
      sundayCheckIn: flag('sundayCheckIn', defaults.sundayCheckIn),
      notifyMinuteOfDay: json.containsKey('notifyMinuteOfDay') && minute == null
          ? null
          : minute is int && notifyChoices.contains(minute)
          ? minute
          : defaults.notifyMinuteOfDay,
      smallCashMinor: smallCash is int && smallCash >= 0
          ? smallCash
          : defaults.smallCashMinor,
    );
  }

  /// Sunday at 18:00.
  static const defaultNotifyMinuteOfDay = 18 * 60;

  /// The times offered for the notification on Sunday, in minutes after
  /// midnight; null is no notification.
  static const notifyChoices = <int?>[9 * 60, 12 * 60, 18 * 60, 20 * 60, null];

  /// The no-spend card on Home.
  final bool noSpendOnHome;

  /// The Sunday check-in card on Home.
  final bool sundayCheckIn;

  /// When on Sunday the check-in notification comes; null for none. Only
  /// while [sundayCheckIn] is on.
  final int? notifyMinuteOfDay;

  /// Cash under this, in minor units, does not break a no-spend day; 0 is
  /// off, and all cash counts as spending.
  final int smallCashMinor;

  /// The small cash amounts offered, in minor units; 0 is off.
  static const smallCashChoices = <int>[0, 5000, 10000, 20000, 50000];

  HabitSettings copyWith({
    bool? noSpendOnHome,
    bool? sundayCheckIn,
    int? Function()? notifyMinuteOfDay,
    int? smallCashMinor,
  }) => HabitSettings(
    noSpendOnHome: noSpendOnHome ?? this.noSpendOnHome,
    sundayCheckIn: sundayCheckIn ?? this.sundayCheckIn,
    notifyMinuteOfDay: notifyMinuteOfDay == null
        ? this.notifyMinuteOfDay
        : notifyMinuteOfDay(),
    smallCashMinor: smallCashMinor ?? this.smallCashMinor,
  );

  Map<String, Object?> toJson() => {
    'noSpendOnHome': noSpendOnHome,
    'sundayCheckIn': sundayCheckIn,
    'notifyMinuteOfDay': notifyMinuteOfDay,
    'smallCashMinor': smallCashMinor,
  };
}

/// `Sunday at 18:00` (the last day of the week, see [lastWeekday]), or
/// `Off`.
String notifyLabel(int? minuteOfDay, {int? weekStartsOn}) {
  if (minuteOfDay == null) return 'Off';
  String two(int n) => n.toString().padLeft(2, '0');
  final day = weekdayFullName(lastWeekday(weekStartsOn));
  return '$day at ${two(minuteOfDay ~/ 60)}:${two(minuteOfDay % 60)}';
}
