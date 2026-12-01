import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_payload.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_schedule.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_settings.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

void main() {
  group('reminder payloads', () {
    test('a kind alone is its name', () {
      expect(reminderPayload(ReminderKind.budget), 'budget');
      expect(reminderPayload(ReminderKind.payday, ''), 'payday');
    });

    test('every kind reads back', () {
      for (final kind in ReminderKind.values) {
        expect(parseReminderPayload(reminderPayload(kind)), ReminderTap(kind));
      }
    });

    test('a bill keeps its due date and name, colons and all', () {
      final id = billReminderId(CalendarDate(2026, 12, 5), 'Rent: flat 2/B');
      final tap = parseReminderPayload(reminderPayload(ReminderKind.bill, id));
      expect(
        tap,
        const ReminderTap(ReminderKind.bill, '2026-12-05/Rent: flat 2/B'),
      );
      expect(tap!.bill!.due, CalendarDate(2026, 12, 5));
      expect(tap.bill!.name, 'Rent: flat 2/B');
    });

    test('a bill without a readable id has no bill', () {
      expect(parseReminderPayload('bill')!.bill, isNull);
      expect(parseReminderPayload('bill:Rent')!.bill, isNull);
      expect(parseReminderPayload('bill:2026-13-40/Rent')!.bill, isNull);
      expect(parseReminderPayload('bill:2026-12-05/')!.bill, isNull);
      expect(parseReminderPayload('budget:2026-12-05/Rent')!.bill, isNull);
    });

    test('nothing, or a kind it does not know, reads as null', () {
      expect(parseReminderPayload(null), isNull);
      expect(parseReminderPayload(''), isNull);
      expect(parseReminderPayload('lottery:1'), isNull);
      expect(parseReminderPayload(':1'), isNull);
    });

    test('a bill reminder carries its bill in the payload', () {
      final reminders = planReminders(
        settings: const ReminderSettings(enabled: true),
        now: DateTime(2026, 12, 1, 8),
        bills: [
          DuePayment(
            name: 'Rent',
            amountMinor: 2000000,
            dueDate: CalendarDate(2026, 12, 3),
          ),
        ],
        dailyDays: 0,
      );
      final bill = reminders.singleWhere((r) => r.kind == ReminderKind.bill);
      expect(bill.payload, 'bill:2026-12-03/Rent');
      final tap = parseReminderPayload(bill.payload)!;
      expect(tap.bill!.name, 'Rent');
    });
  });
}
