import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/hours/contract.dart';
import 'package:pesaclarity/src/domain/hours/hours.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

const _contract = Contract(
  id: 1,
  client: 'Darkzel Solutions Ltd',
  currency: 'USD',
  rateMinor: 25000,
  minDays: 20,
  maxDays: 22,
  withholdingRate: 500,
  projects: [
    ContractProject(id: 1, name: 'ETL pipeline'),
    ContractProject(id: 2, name: 'Backend'),
    ContractProject(id: 3, name: 'AI system'),
  ],
);

var _id = 0;

HourEntry _e(int project, CalendarDate day, double hours, {int? invoice}) =>
    HourEntry(
      id: ++_id,
      client: _contract.client,
      what: 'Work',
      day: day,
      minutes: (hours * 60).round(),
      projectId: project,
      invoiceId: invoice,
    );

/// The mockup's November: 51 h of ETL, 58 h of Backend and 32 h of AI.
List<HourEntry> _november() {
  final out = <HourEntry>[];
  final days = [
    for (var d = CalendarDate(2026, 11, 2); d.month == 11; d = d.addDays(1))
      if (d.weekday <= DateTime.friday) d,
  ];
  void spread(int project, double hours) {
    var left = hours;
    for (final d in days) {
      if (left <= 0) break;
      final h = left >= 3 ? 3.0 : left;
      out.add(_e(project, d, h));
      left -= h;
    }
  }

  spread(1, 51);
  spread(2, 58);
  spread(3, 32);
  return out;
}

void main() {
  test('the mockup November bills as it shows', () {
    final bill = billContract(_contract, _november());
    expect(bill.lines.map((l) => l.project.name), [
      'ETL pipeline',
      'Backend',
      'AI system',
    ]);
    String days(ContractLine l) => daysText(l.billedMinutes, 480);
    expect(bill.lines.map(days), ['6.375', '7.25', '4']);
    expect(bill.lines.map((l) => l.amountMinor), [159375, 181250, 100000]);
    expect(bill.totalMinor, 440625);
    expect(bill.withheldMinor, 22031);
    expect(bill.netMinor, 418594);
    expect(bill.minutes, 141 * 60);
    expect(daysText(bill.billedMinutes, 480), '17.625');
    expect(daysShort(bill.billedMinutes, 480), '17.6');
    expect(
      bill.detail(bill.lines.first, (m) => '${m ~/ 100}'),
      '6.375 days × 250',
    );
  });

  test('half-up rounding in minor units', () {
    expect(roundHalfUp(5, 2), 3);
    expect(roundHalfUp(4, 2), 2);
    expect(roundHalfUp(22031, 1), 22031);
    expect(roundHalfUp(440625 * 500, 10000), 22031);
  });

  test('part days: by the hour, half days and full days', () {
    final mon = CalendarDate(2026, 11, 2);
    final entries = [_e(1, mon, 3), _e(2, mon, 2)];
    int billed(PartDay rule) => billContract(
      Contract(
        id: 1,
        client: 'Darkzel',
        currency: 'USD',
        rateMinor: 25000,
        partDay: rule,
        projects: _contract.projects,
      ),
      entries,
    ).billedMinutes;
    expect(billed(PartDay.exactHours), 300);
    // 5 h of an 8 h day is more than a half: a full day, shared 3:2.
    expect(billed(PartDay.halfDay), 480);
    expect(billed(PartDay.fullDay), 480);
    expect(billedDayMinutes(180, 480, PartDay.halfDay), 240);
    expect(billedDayMinutes(600, 480, PartDay.fullDay), 960);
  });

  test('by the hour bills hours × rate', () {
    final bill = billContract(
      const Contract(
        id: 1,
        client: 'Darkzel',
        currency: 'KES',
        pricing: ContractPricing.byHour,
        rateMinor: 300000,
        projects: [ContractProject(id: 1, name: 'Audit')],
      ),
      [_e(1, CalendarDate(2026, 11, 2), 1.5)],
    );
    expect(bill.totalMinor, 450000);
    expect(bill.withheldMinor, 0);
    expect(
      bill.detail(bill.lines.single, (m) => '${m ~/ 100}'),
      '1.5 h × 3000',
    );
  });

  test('a project with its own rate, and one in another currency left out', () {
    final bill = billContract(
      const Contract(
        id: 1,
        client: 'Darkzel',
        currency: 'USD',
        rateMinor: 25000,
        projects: [
          ContractProject(id: 1, name: 'ETL', rateMinor: 30000),
          ContractProject(
            id: 2,
            name: 'Local',
            rateMinor: 2000000,
            currency: 'KES',
          ),
        ],
      ),
      [
        _e(1, CalendarDate(2026, 11, 2), 8),
        _e(2, CalendarDate(2026, 11, 3), 8),
      ],
    );
    expect(bill.lines.single.amountMinor, 30000);
    expect(bill.currency, 'USD');
  });

  test('a project in another currency bills on its own invoice', () {
    const c = Contract(
      id: 1,
      client: 'Darkzel',
      currency: 'USD',
      rateMinor: 25000,
      withholdingRate: 300,
      projects: [
        ContractProject(id: 1, name: 'ETL'),
        ContractProject(
          id: 2,
          name: 'Local',
          rateMinor: 2000000,
          currency: 'KES',
        ),
        ContractProject(id: 3, name: 'Docs', currency: 'USD'),
      ],
    );
    expect(contractCurrencies(c), ['USD', 'KES']);
    final entries = [
      _e(1, CalendarDate(2026, 11, 2), 8),
      _e(2, CalendarDate(2026, 11, 3), 4),
      _e(3, CalendarDate(2026, 11, 4), 8),
    ];
    final usd = billContract(c, entries);
    expect(usd.currency, 'USD');
    expect(usd.lines.map((l) => l.project.name), ['ETL', 'Docs']);
    expect(usd.totalMinor, 50000);
    final kes = billContract(c, entries, currency: 'KES');
    expect(kes.currency, 'KES');
    expect(kes.lines.single.project.name, 'Local');
    expect(kes.totalMinor, 1000000);
    expect(kes.withheldMinor, 30000, reason: "the contract's 3%");
  });

  test('fill: empty weekdays up to the minimum, never logged days', () {
    final month = YearMonth(2026, 11);
    final logged = {
      CalendarDate(2026, 11, 2): 300,
      CalendarDate(2026, 11, 7): 120, // a Saturday
    };
    final days = daysToFill(_contract, month, logged);
    expect(days.first.$1, CalendarDate(2026, 11, 3));
    expect(days.every((d) => d.$1.weekday <= DateTime.friday), isTrue);
    expect(days.map((d) => d.$1), isNot(contains(CalendarDate(2026, 11, 2))));
    // 7 h logged: 19 full days and an hour make 20 days exactly.
    expect(days.length, 20);
    expect(days.last.$2, 60);
    expect(days.fold(420, (sum, d) => sum + d.$2), 20 * 480);
    // A custom target of 18.5 days, and one of nothing.
    final custom = daysToFill(
      _contract,
      month,
      logged,
      targetMinutes: 18 * 480 + 240,
    );
    expect(custom.fold(420, (sum, d) => sum + d.$2), 18 * 480 + 240);
    expect(daysToFill(_contract, month, logged, targetMinutes: 0), isEmpty);
    expect(weekdaysIn(month), 21);
    const open = Contract(id: 2, client: 'A', currency: 'KES', rateMinor: 1);
    expect(daysToFill(open, month, const {}).length, 21);
  });

  test('account numbers are masked on screen', () {
    expect(maskedNumber('0180212344417'), '01802***4417');
    expect(maskedNumber('4417'), '4417');
    expect(maskedNumber('123454417'), '***4417');
  });
}
