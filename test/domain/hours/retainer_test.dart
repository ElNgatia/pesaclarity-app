import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/hours/contract.dart';
import 'package:pesaclarity/src/domain/hours/hours.dart';
import 'package:pesaclarity/src/domain/reminders/reminder_schedule.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

const _kamau = Contract(
  id: 7,
  client: 'Kamau Ltd',
  currency: 'KES',
  pricing: ContractPricing.retainer,
  rateMinor: 450000,
  feeMinor: 9000000,
  includedMinutes: 20 * 60,
  projects: [ContractProject(id: 1, name: 'Advisory')],
);

var _id = 0;

HourEntry _e(CalendarDate day, int minutes, {int project = 1, int? invoice}) =>
    HourEntry(
      id: ++_id,
      client: 'Kamau Ltd',
      what: 'Advice',
      day: day,
      minutes: minutes,
      projectId: project,
      invoiceId: invoice,
    );

Contract _with({Rollover rollover = Rollover.none, int? withholding}) =>
    Contract(
      id: _kamau.id,
      client: _kamau.client,
      currency: _kamau.currency,
      pricing: ContractPricing.retainer,
      rateMinor: _kamau.rateMinor,
      feeMinor: _kamau.feeMinor,
      includedMinutes: _kamau.includedMinutes,
      rollover: rollover,
      withholdingRate: withholding,
      projects: _kamau.projects,
    );

void main() {
  group('billRetainer', () {
    test("the mockup's December: 26 of 20 hours, 6 over at 4,500", () {
      final bill = billRetainer(_kamau, [
        _e(CalendarDate(2026, 12, 1), 10 * 60),
        _e(CalendarDate(2026, 12, 2), 10 * 60, invoice: 3),
        _e(CalendarDate(2026, 12, 3), 6 * 60),
      ]);
      expect(bill.usedMinutes, 26 * 60);
      expect(bill.allowanceMinutes, 20 * 60);
      expect(bill.overMinutes, 6 * 60);
      expect(bill.overageMinor, 2700000);
      expect(bill.feeMinor, 9000000);
      expect(bill.totalMinor, 11700000);
      expect(bill.netMinor, 11700000);
      // Hours already on an invoice stay off this one.
      expect(bill.entryIds, hasLength(2));
    });

    test('under the cap bills only the fee, and leaves hours unused', () {
      final bill = billRetainer(_kamau, [
        _e(CalendarDate(2026, 12, 1), 12 * 60),
      ]);
      expect(bill.overMinutes, 0);
      expect(bill.overageMinor, 0);
      expect(bill.totalMinor, 9000000);
      expect(bill.unusedMinutes, 8 * 60);
    });

    test('part hours over bill by the minute, halves up', () {
      const odd = Contract(
        id: 1,
        client: 'A',
        currency: 'KES',
        pricing: ContractPricing.retainer,
        rateMinor: 333,
        feeMinor: 1000,
        includedMinutes: 60,
        projects: [ContractProject(id: 1, name: 'A')],
      );
      // 90 minutes: 30 over at 333 an hour is 166.5, so 167.
      final bill = billRetainer(odd, [_e(CalendarDate(2026, 1, 5), 90)]);
      expect(bill.overageMinor, 167);
    });

    test('withholding is on the fee and the extra hours', () {
      final bill = billRetainer(_with(withholding: 500), [
        _e(CalendarDate(2026, 12, 1), 26 * 60),
      ]);
      expect(bill.withheldMinor, 585000);
      expect(bill.netMinor, 11700000 - 585000);
    });

    test('rolls over last month\'s unused hours only when it says', () {
      final november = [_e(CalendarDate(2026, 11, 3), 15 * 60)];
      final december = [_e(CalendarDate(2026, 12, 1), 26 * 60)];
      final none = billRetainer(_kamau, december, previous: november);
      expect(none.carriedMinutes, 0);
      final rolled = billRetainer(
        _with(rollover: Rollover.nextMonth),
        december,
        previous: november,
      );
      expect(rolled.carriedMinutes, 5 * 60);
      expect(rolled.allowanceMinutes, 25 * 60);
      expect(rolled.overMinutes, 60);
      expect(rolled.overageMinor, 450000);
    });

    test('hours off its projects and not billable are left out', () {
      final bill = billRetainer(_kamau, [
        _e(CalendarDate(2026, 12, 1), 25 * 60, project: 9),
        HourEntry(
          id: ++_id,
          client: 'Kamau Ltd',
          what: 'Lunch',
          day: CalendarDate(2026, 12, 1),
          minutes: 600,
          billable: false,
          projectId: 1,
        ),
      ]);
      expect(bill.usedMinutes, 0);
      expect(bill.entryIds, isEmpty);
    });
  });

  group('invoice days', () {
    test('the day itself, or the month end when it is shorter', () {
      expect(invoiceDayIn(YearMonth(2026, 2), 28), CalendarDate(2026, 2, 28));
      expect(invoiceDayIn(YearMonth(2026, 2), 31), CalendarDate(2026, 2, 28));
      expect(
        nextInvoiceDay(CalendarDate(2026, 12, 5), 1),
        CalendarDate(2027, 1, 1),
      );
      expect(
        nextInvoiceDay(CalendarDate(2026, 12, 5), 5),
        CalendarDate(2026, 12, 5),
      );
    });

    test('a reminder at 9 on the next invoice day, never one passed', () {
      final early = retainerReminders(
        now: DateTime(2026, 12, 1, 8),
        retainers: [(id: 7, client: 'Kamau', day: 1)],
      ).single;
      expect(early.at, DateTime(2026, 12, 1, 9).toUtc());
      expect(early.kind, ReminderKind.retainerInvoice);
      expect(early.title, "Kamau's retainer invoice");
      expect(early.target, '7');
      final late = retainerReminders(
        now: DateTime(2026, 12, 1, 10),
        retainers: [(id: 7, client: 'Kamau', day: 1)],
      ).single;
      expect(late.at, DateTime(2027, 1, 1, 9).toUtc());
    });
  });
}
