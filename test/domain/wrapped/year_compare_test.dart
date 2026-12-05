import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/wrapped/money_type.dart';
import 'package:pesaclarity/src/domain/wrapped/year_compare.dart';

import '../../helpers/year_review_sample.dart';

const _planner = YearCompareCard(
  type: MoneyType.planner,
  keptPercent: 30,
  familyPercent: 5,
  billPercent: 20,
  weekendPercent: 45,
  cashPercent: 10,
  noSpendDays: 60,
);

void main() {
  test('a card goes through its code and back unchanged', () {
    final mine = YearCompareCard.of(sampleYearReview().now);
    final text = mine.encode();
    expect(text, startsWith('pcyear1:'));
    expect(YearCompareCard.decode(text), mine);
    expect(YearCompareCard.decode(_planner.encode()), _planner);
    const nothingIn = YearCompareCard(
      type: MoneyType.balancer,
      keptPercent: null,
      familyPercent: 0,
      billPercent: 0,
      weekendPercent: 0,
      cashPercent: 0,
      noSpendDays: 0,
    );
    expect(YearCompareCard.decode(nothingIn.encode()), nothingIn);
  });

  test('the code holds no amount or name', () {
    final review = sampleYearReview();
    final text = YearCompareCard.of(review.now).encode();
    for (final p in [...review.now.places, ...review.now.people]) {
      expect(text, isNot(contains(p.name)));
    }
    expect(text, isNot(contains('${review.now.inMinor}')));
    expect(text.length, lessThan(64));
  });

  test('anything else reads as nothing', () {
    for (final bad in [
      null,
      '',
      'hello',
      'pcyear2:planner.30.5.20.45.10.60',
      'pcyear1:planner.30.5.20.45.10',
      'pcyear1:planner.30.5.20.45.10.60.1',
      'pcyear1:spender.30.5.20.45.10.60',
      'pcyear1:planner.101.5.20.45.10.60',
      'pcyear1:planner.30.5.20.45.10.367',
      'pcyear1:planner.-3.5.20.45.10.60',
      'pcyear1:planner.30.x.20.45.10.60',
      'pcyear1:planner.30.5.20.45.10.0060',
      'pcshare-join:abc',
      'pcyear1:${'1' * 80}',
    ]) {
      expect(YearCompareCard.decode(bad), isNull, reason: '$bad');
    }
  });

  test('two to three lines in common or apart, in percents only', () {
    final mine = YearCompareCard.of(sampleYearReview().now);
    for (final theirs in [mine, _planner]) {
      final lines = compareLines(mine, theirs);
      expect(lines.length, inInclusiveRange(2, 3));
      for (final l in lines) {
        expect(l, isNot(contains('KES')));
      }
    }
    expect(compareLines(_planner, _planner).first, contains('both'));
  });
}
