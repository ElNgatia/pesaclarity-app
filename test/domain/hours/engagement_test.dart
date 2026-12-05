import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/hours/engagement.dart';
import 'package:pesaclarity/src/domain/spaces/business_setup.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

Engagement _shop({
  List<Milestone>? milestones,
  List<JobChange> changes = const [
    JobChange(name: 'Blog', amountMinor: 2500000),
    JobChange(name: 'M-Pesa checkout', amountMinor: 2000000),
  ],
  int? retention = 1000,
}) => Engagement(
  client: 'Wanjiru Crafts',
  name: 'Shop website',
  currency: 'KES',
  quoteMinor: 40000000,
  changes: changes,
  retention: retention,
  milestones:
      milestones ??
      const [
        Milestone(name: 'Deposit', percent: 3000),
        Milestone(name: 'Design done', percent: 2000),
        Milestone(name: 'Site live', percent: 4000),
      ],
);

void main() {
  test("the mockup's shop website: 400,000 and 45,000 of changes", () {
    final job = _shop();
    expect(job.totalMinor, 44500000);
    final a = jobAmounts(job);
    expect(a.milestones, [13350000, 8900000, 17800000]);
    expect(a.retention, 4450000);
    expect(sharesNamed(job), 10000);
    expect(a.milestones.fold(0, (s, m) => s + m) + a.retention, 44500000);
  });

  test('shares add up to the exact price when each would round', () {
    const job = Engagement(
      client: 'A',
      name: 'B',
      currency: 'KES',
      quoteMinor: 100,
      milestones: [
        Milestone(name: '1', percent: 3333),
        Milestone(name: '2', percent: 3333),
        Milestone(name: '3', percent: 3334),
      ],
    );
    final a = jobAmounts(job);
    expect(a.milestones, [33, 34, 33]);
    expect(a.milestones.fold(0, (s, m) => s + m), 100);
    expect(a.retention, 0);
  });

  test('halves round up', () {
    const job = Engagement(
      client: 'A',
      name: 'B',
      currency: 'KES',
      quoteMinor: 5,
      milestones: [
        Milestone(name: '1', percent: 5000),
        Milestone(name: '2', percent: 5000),
      ],
    );
    expect(jobAmounts(job).milestones, [3, 2]);
  });

  test('a milestone of its own amount keeps it; shares are of the price', () {
    final job = _shop(
      changes: const [],
      retention: null,
      milestones: const [
        Milestone(name: 'Deposit', amountMinor: 5000000),
        Milestone(name: 'Rest', percent: 5000),
      ],
    );
    expect(jobAmounts(job).milestones, [5000000, 20000000]);
  });

  test('what is held back is due its days after the last milestone', () {
    expect(
      retentionDue(_shop(), CalendarDate(2026, 12, 10)),
      CalendarDate(2027, 2, 8),
    );
  });

  test('every milestone done', () {
    expect(_shop().allDone, isFalse);
    expect(
      _shop(
        milestones: [
          Milestone(
            name: 'All',
            percent: 9000,
            doneOn: CalendarDate(2026, 1, 1),
          ),
        ],
      ).allDone,
      isTrue,
    );
  });

  group('How do you charge?', () {
    test('keeps every choice, and reads none from old setups', () {
      const setup = BusinessSetup(
        sells: BusinessSells.services,
        charges: {ChargeBy.time, ChargeBy.retainer, ChargeBy.commission},
      );
      final back = BusinessSetup.fromJson(setup.toJson());
      expect(back.charges, {
        ChargeBy.time,
        ChargeBy.retainer,
        ChargeBy.commission,
      });
      expect(BusinessSetup.fromJson({'sells': 'services'}).charges, isEmpty);
      expect(
        BusinessSetup.fromJson({
          'charges': ['project', 'nonsense'],
        }).charges,
        {ChargeBy.project},
      );
    });
  });
}
