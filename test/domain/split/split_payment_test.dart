import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/insights/spending_charts.dart';
import 'package:pesaclarity/src/domain/ledger/activity_feed.dart';
import 'package:pesaclarity/src/domain/ledger/fuliza.dart';
import 'package:pesaclarity/src/domain/plan/month_plan.dart';
import 'package:pesaclarity/src/domain/plan/plan_inputs.dart';
import 'package:pesaclarity/src/domain/split/split_payment.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

import '../fixtures.dart';

// Made-up figures: rent and water paid together to a sample landlord.
const housing = 1;
const utilities = 2;

const rent = TransactionPart(
  amountMinor: 2500000,
  categoryId: housing,
  note: 'Rent',
);
const water = TransactionPart(
  amountMinor: 140000,
  categoryId: utilities,
  note: 'Water',
);

PartCategory? _category(int id) => (
  categoryId: id,
  subcategoryId: null,
  type: CategoryType.expense,
  isDailySpending: false,
);

void main() {
  group('balance', () {
    test('left to split counts down to zero', () {
      expect(leftToSplit(kes(26400), const [rent]), kes(1400));
      expect(leftToSplit(kes(26400), const [rent, water]), 0);
      expect(leftToSplit(kes(26000), const [rent, water]), -kes(400));
    });

    test('a split needs two parts, each with a category, adding up', () {
      expect(checkSplit(kes(26400), const [rent, water]), isNull);
      expect(checkSplit(kes(26400), const [rent]), SplitProblem.tooFewParts);
      expect(
        checkSplit(kes(26400), const [
          rent,
          TransactionPart(amountMinor: 140000, categoryId: null),
        ]),
        SplitProblem.noCategory,
      );
      expect(
        checkSplit(kes(27000), const [rent, water]),
        SplitProblem.notBalanced,
      );
    });
  });

  group('a remembered rule', () {
    final rule = SplitRule.suggestedFrom(const [rent, water]);

    test('suggests fixed parts with the last taking the rest', () {
      expect(rule.parts.map((p) => p.mode), [
        SplitRuleMode.fixed,
        SplitRuleMode.rest,
      ]);
      expect(rule.fixedMinor, kes(25000));
    });

    test('splits a new amount: the rest part takes the change', () {
      expect(rule.apply(kes(26900)), [rent, water.withAmount(kes(1900))]);
    });

    test('shares take their percentage, the last share the rounding', () {
      const halves = SplitRule(
        parts: [
          SplitRulePart(mode: SplitRuleMode.share, categoryId: 1, value: 3333),
          SplitRulePart(mode: SplitRuleMode.share, categoryId: 2, value: 6667),
        ],
      );
      final parts = halves.apply(1000)!;
      expect(parts.map((p) => p.amountMinor), [333, 667]);
      expect(leftToSplit(1000, parts), 0);
    });

    test('cannot split under its fixed parts, and that looks off', () {
      expect(rule.apply(kes(20000)), isNull);
      expect(rule.looksOff(kes(20000)), isTrue);
    });

    test('a rest far from its average looks off; near it does not', () {
      expect(rule.looksOff(kes(26500), restAverageMinor: kes(1400)), isFalse);
      expect(rule.looksOff(kes(31000), restAverageMinor: kes(1400)), isTrue);
      expect(rule.looksOff(kes(25200), restAverageMinor: kes(1400)), isTrue);
    });

    test('round-trips through JSON', () {
      final back = SplitRule.fromJson(rule.toJson(), askIfOff: false);
      expect(back.apply(kes(26400)), rule.apply(kes(26400)));
      expect(back.askIfOff, isFalse);
    });
  });

  group('changes', () {
    test('an edited total goes to the rest part', () {
      expect(adjustToTotal(const [rent, water], kes(26000)), [
        rent,
        water.withAmount(kes(1000)),
      ]);
      expect(adjustToTotal(const [rent, water], kes(24000)), isNull);
      expect(adjustToTotal(const [rent, water], kes(27000), restIndex: 0), [
        rent.withAmount(kes(25600)),
        water,
      ]);
    });

    test('a refund comes off its part, never below zero', () {
      expect(refundAgainst(const [rent, water], 1, kes(400)), [
        rent,
        water.withAmount(kes(1000)),
      ]);
      expect(refundAgainst(const [rent, water], 1, kes(2000)), [
        rent.withAmount(kes(24400)),
        water.withAmount(0),
      ]);
    });
  });

  group('splitIntoParts', () {
    final payment = entry(
      id: 7,
      at: eat(2026, 12, 1),
      amount: kes(26400),
      fee: kes(50),
      categoryId: housing,
      kind: TransactionKind.paybill,
      balanceAfter: kes(5000),
    );

    test('reads a split payment as its parts; the fee stays a fee', () {
      final read = splitIntoParts(
        [payment],
        {
          7: const [rent, water],
        },
        _category,
      );
      expect(read.map((e) => (e.categoryId, e.amountMinor, e.feeMinor)), [
        (housing, kes(25000), kes(50)),
        (utilities, kes(1400), 0),
      ]);
      expect(read.every((e) => e.isSplitPart && e.id == 7), isTrue);
      expect(read.map((e) => e.balanceAfterMinor), [null, kes(5000)]);
      expect(read.map((e) => e.note), ['Rent', 'Water']);
    });

    test('leaves payments that are not split alone', () {
      expect(splitIntoParts([payment], const {}, _category), [payment]);
      expect(
        splitIntoParts(
          [payment],
          {
            8: const [rent],
          },
          _category,
        ),
        [payment],
      );
    });

    test('shares a converted amount out in proportion', () {
      final converted = entry(id: 7, at: eat(2026, 12, 1), amount: 999);
      final read = splitIntoParts(
        [converted],
        {
          7: const [rent, water],
        },
        _category,
      );
      expect(read.map((e) => e.amountMinor).reduce((a, b) => a + b), 999);
    });

    test('Insights counts each part in its own category, the fee once', () {
      final parts = splitIntoParts(
        [payment],
        {
          7: const [rent, water],
        },
        _category,
      );
      final totals = <SliceKey, int>{};
      for (final e in parts) {
        for (final (key, amount) in spendingPartsOf(
          e,
          FulizaLedger.of(parts),
        )) {
          totals[key] = (totals[key] ?? 0) + amount;
        }
      }
      expect(totals[const CategorySlice(housing)], kes(25000));
      expect(totals[const CategorySlice(utilities)], kes(1400));
      expect(totals[const FeesSlice()], kes(50));
    });

    test('Activity filtered by Utilities lists the water part alone', () {
      final parts = splitIntoParts(
        [payment],
        {
          7: const [rent, water],
        },
        _category,
      );
      const filter = ActivityFilter(categoryId: utilities);
      final shown = parts.where((e) => filter.matches(e)).toList();
      expect(shown.single.amountMinor, kes(1400));
      expect(shown.single.isSplitPart, isTrue);
    });
  });

  group('Plan', () {
    final month = YearMonth(2026, 12);
    final categories = [
      const PlanCategory(id: housing, type: CategoryType.expense),
      const PlanCategory(id: utilities, type: CategoryType.expense),
    ];
    final house = RecurringBill(
      id: 3,
      name: 'House',
      amountMinor: kes(26400),
      frequency: RecurrenceFrequency.monthly,
      startDate: CalendarDate(2026, 1, 1),
      parts: [
        BillPart(name: 'Rent', categoryId: housing, amountMinor: kes(25000)),
        BillPart(
          name: 'Water',
          categoryId: utilities,
          amountMinor: kes(1400),
          isAbout: true,
        ),
      ],
    );

    test('a bill with parts plans each in its own category', () {
      final plan = MonthPlan.build(
        month: month,
        recurring: [house],
        items: const [],
        categories: categories,
      );
      expect(plan.lines.map((l) => (l.billName, l.name, l.categoryId)), [
        ('House', 'Rent', housing),
        ('House', 'Water', utilities),
      ]);
    });

    test('one split payment pays both parts, each in its category', () {
      final plan = MonthPlan.build(
        month: month,
        recurring: [house],
        items: const [],
        categories: categories,
      );
      final parts = splitIntoParts(
        [
          entry(
            id: 9,
            at: eat(2026, 12, 1),
            amount: kes(26400),
            categoryId: housing,
          ),
        ],
        {
          9: const [rent, water],
        },
        _category,
      );
      final review = MonthReview.of(plan, parts);
      final byCategory = {for (final c in review.categories) c.categoryId: c};
      expect(byCategory[housing]!.actualMinor, kes(25000));
      expect(byCategory[utilities]!.actualMinor, kes(1400));
      expect(byCategory[housing]!.status, PlanStatus.done);
      expect(byCategory[utilities]!.status, PlanStatus.done);
    });

    test('an about part plans for its last 3 months on average', () {
      expect(
        aboutAmount([kes(1200), kes(1400), kes(1600)], kes(1000)),
        kes(1400),
      );
      expect(
        aboutAmount([kes(9), kes(1200), kes(1400), kes(1600)], 0),
        kes(1400),
      );
      expect(aboutAmount(const [], kes(1000)), kes(1000));
    });
  });

  test('a split part reads as its own amount, not its posted entry', () {
    final part = splitIntoParts(
      [entry(id: 4, at: eat(2026, 12, 1), amount: kes(26400))],
      {
        4: const [rent, water],
      },
      _category,
    ).last;
    expect(part.isSplitPart, isTrue);
    expect(part.splitWholeMinor, kes(26400));
    expect(part.splitIndex, 1);
  });
}
