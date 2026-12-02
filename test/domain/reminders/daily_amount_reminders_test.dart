import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/reminders/daily_amount_reminders.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_schedule.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_settings.dart';

import '../fixtures.dart';

void main() {
  // Tuesday 1 December 2026, 06:00 in Nairobi.
  final early = eat(2026, 12, 1, 6);
  const all = DailyAmountReminders(
    morning: true,
    evening: true,
    milestones: true,
  );

  test('all off until turned on', () {
    expect(const DailyAmountReminders().anyOn, isFalse);
    expect(
      dailyAmountReminders(
        settings: const DailyAmountReminders(),
        now: early,
        dailyMinor: 125000,
      ),
      isEmpty,
    );
  });

  test('the morning says no amount unless the lock screen may show one', () {
    final hidden = dailyAmountReminders(
      settings: all,
      now: early,
      dailyMinor: 125000,
      days: 1,
    );
    expect(hidden.single.body, privateDailyAmountText);
    expect(hidden.single.at, eat(2026, 12, 1, 7, 30).toUtc());
    final shown = dailyAmountReminders(
      settings: all.copyWith(amountsOnLockScreen: true),
      now: early,
      dailyMinor: 125000,
      days: 1,
    );
    expect(shown.single.body, "Today's amount: KES 1,250");
  });

  test('the evening comes only when it helps', () {
    const open = DailyAmountReminders(evening: true, amountsOnLockScreen: true);
    expect(
      dailyAmountReminders(
        settings: open,
        now: early,
        dailyMinor: 125000,
        spentTodayMinor: 40000,
      ),
      isEmpty,
    );
    expect(
      dailyAmountReminders(
        settings: open,
        now: early,
        dailyMinor: 125000,
        spentTodayMinor: 95000,
      ).single.body,
      "KES 300 left of today's amount",
    );
    expect(
      dailyAmountReminders(
        settings: open,
        now: early,
        dailyMinor: 125000,
        spentTodayMinor: 165000,
        runNow: 9,
        freezesHeld: 1,
      ).single.body,
      'Today is over by KES 400. A freeze will keep your run.',
    );
    expect(
      dailyAmountReminders(
        settings: open.copyWith(everyEvening: true),
        now: early,
        dailyMinor: 125000,
      ).single.kind,
      ReminderKind.dailyAmount,
    );
  });

  test('a milestone at 7 days, kept at its time and sent once', () {
    final first = dailyAmountReminders(
      settings: const DailyAmountReminders(milestones: true),
      now: early,
      runNow: 7,
    );
    expect(first.single.body, '7 days within your daily amount 🔥');
    final at = first.single.at;
    expect(
      dailyAmountReminders(
        settings: const DailyAmountReminders(milestones: true),
        now: eat(2026, 12, 1, 9),
        runNow: 7,
        milestoneAt: at,
      ),
      isEmpty,
    );
    expect(
      dailyAmountReminders(
        settings: const DailyAmountReminders(milestones: true),
        now: early,
        runNow: 8,
      ),
      isEmpty,
    );
  });

  test('nothing in quiet hours', () {
    final late = dailyAmountReminders(
      settings: const DailyAmountReminders(
        everyEvening: true,
        eveningMinute: 22 * 60,
      ),
      now: early,
      dailyMinor: 125000,
    );
    expect(late, isEmpty);
    const quiet = DailyAmountReminders();
    expect(quiet.isQuiet(21 * 60), isTrue);
    expect(quiet.isQuiet(6 * 60 + 59), isTrue);
    expect(quiet.isQuiet(7 * 60), isFalse);
  });

  test('settings keep the daily amount reminders', () {
    const s = ReminderSettings(
      dailyAmount: DailyAmountReminders(morning: true, morningMinute: 400),
    );
    expect(ReminderSettings.fromJson(s.toJson()), s);
    expect(ReminderSettings.fromJson(const {}).dailyAmount.anyOn, isFalse);
  });
}
