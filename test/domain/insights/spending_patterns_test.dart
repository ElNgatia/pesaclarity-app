import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/insights/spending_patterns.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

var _id = 1;

/// Money out to [name]; every name here is made up.
LedgerEntry paid(String? name, DateTime at, int amount, {String? note}) =>
    LedgerEntry(
      id: _id++,
      accountId: 1,
      occurredAt: at,
      amountMinor: amount,
      direction: TransactionDirection.outflow,
      kind: TransactionKind.till,
      payeeName: name,
      note: note,
    );

void main() {
  group('yourWeekOf', () {
    // Monday 7 December 2026.
    final monday = CalendarDate(2026, 12, 7);
    final entries = [
      paid('Green Basket', eat(2026, 11, 30), kes(1000)),
      paid('Green Basket', eat(2026, 12, 6), kes(800)),
      // The four weeks before: 2,000 a week on average.
      paid('Green Basket', eat(2026, 11, 25), kes(2500)),
      paid('Green Basket', eat(2026, 11, 18), kes(1500)),
      // Today's is this week's, not last week's.
      paid('Green Basket', eat(2026, 12, 7), kes(9000)),
    ];

    test('reads last week against usual on the first day of the week', () {
      final week = yourWeekOf(entries, today: monday)!;
      expect(week.start, CalendarDate(2026, 11, 30));
      expect(week.end, CalendarDate(2026, 12, 6));
      expect(week.spentMinor, kes(1800));
      expect(week.usualMinor, kes(2000));
      expect(week.percentVsUsual, -10);
      expect(week.vsUsualLabel, '10% under usual');
    });

    test('shows on no other day', () {
      expect(yourWeekOf(entries, today: monday.addDays(1)), isNull);
    });

    test('follows the week start setting', () {
      expect(
        yourWeekOf(entries, today: monday, weekStartsOn: DateTime.sunday),
        isNull,
      );
    });

    test('has no usual without earlier spending', () {
      final week = yourWeekOf(entries.take(2), today: monday)!;
      expect(week.usualMinor, isNull);
      expect(week.vsUsualLabel, isNull);
    });
  });

  group('onRepeat', () {
    final november = YearMonth(2026, 11);
    final entries = [
      // A subscription paid once a month since September.
      for (final m in [9, 10, 11])
        paid('Streamflix', eat(2026, m, 3), kes(1100)),
      // Rides up from 2 to 4.
      for (final d in [2, 9]) paid('Ride Co', eat(2026, 10, d), kes(300)),
      for (final d in [1, 4, 8, 12])
        paid('Ride Co', eat(2026, 11, d), kes(350)),
      // Lunch five times.
      for (final d in [2, 3, 4, 5, 6])
        paid('Corner Cafe', eat(2026, 11, d), kes(200)),
      // Twice is not on repeat.
      for (final d in [2, 3]) paid('Hardware', eat(2026, 11, d), kes(900)),
    ];

    test('puts regular payees first, then the most paid', () {
      final found = onRepeat(entries, month: november);
      expect(found.map((p) => p.name), [
        'Streamflix',
        'Corner Cafe',
        'Ride Co',
      ]);
      expect(found.first.monthlySince, YearMonth(2026, 9));
      expect(found[1].isUp, isFalse);
      expect(found[2].count, 4);
      expect(found[2].previousCount, 2);
      expect(found[2].isUp, isTrue);
      expect(found[2].totalMinor, kes(1400));
    });

    test('a monthly payment needs three months in a row', () {
      final found = onRepeat(entries.skip(1), month: november);
      expect(found.map((p) => p.name), isNot(contains('Streamflix')));
    });
  });

  group('dearestWeekdayOf', () {
    final today = CalendarDate(2026, 12, 7);

    test('names the dearest and cheapest days', () {
      final found = dearestWeekdayOf([
        // Fridays and Tuesdays.
        paid('Bar', eat(2026, 12, 4), kes(2000)),
        paid('Bar', eat(2026, 11, 27), kes(2000)),
        paid('Shop', eat(2026, 12, 1), kes(1000)),
        paid('Shop', eat(2026, 11, 24), kes(1000)),
      ], today: today)!;
      expect(found.dearest, DateTime.friday);
      expect(found.cheapest, DateTime.tuesday);
      expect(found.timesLabel, '2×');
    });

    test('says nothing when days cost much the same', () {
      expect(
        dearestWeekdayOf([
          paid('Shop', eat(2026, 12, 4), kes(1100)),
          paid('Shop', eat(2026, 12, 1), kes(1000)),
        ], today: today),
        isNull,
      );
    });
  });

  group('search suggestions', () {
    final entries = [
      for (var i = 0; i < 3; i++)
        paid('Green Basket', eat(2026, 11, i + 1), kes(500)),
      paid('Nairobi Water', eat(2026, 11, 5), kes(900), note: 'basket bill'),
      paid('Sunrise Cafe', eat(2026, 11, 6), kes(300)),
    ];

    test('match the start of a word in the name, most paid first', () {
      final found = payeeSuggestions(entries, query: 'bas');
      expect(found.single.name, 'Green Basket');
      expect(found.single.count, 3);
      expect(found.single.totalMinor, kes(1500));
      expect(payeeSuggestions(entries, query: 'ater'), isEmpty);
    });

    test('offer the most paid payees for an empty search', () {
      expect(
        payeeSuggestions(entries, query: '', limit: 2).map((p) => p.name),
        ['Green Basket', 'Nairobi Water'],
      );
    });

    test('count notes holding the search', () {
      expect(noteMatches(entries, 'Basket'), 1);
      expect(noteMatches(entries, ' '), 0);
    });
  });
}
