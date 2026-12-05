// "Your year" for the marketing screenshots and the accessibility check:
// every card of a made-up person's year, with a business (README,
// Screenshots).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/wrapped/money_type.dart';
import 'package:pesaclarity/src/domain/wrapped/year_compare.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrap_sounds.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrapped_providers.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/wrap_compare_screen.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/wrap_share_sheet.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/your_year_screen.dart';

import '../helpers/year_review_sample.dart';
import 'harness.dart';

void main() {
  final review = sampleYearReview(businesses: [sampleBusinessYear()]);
  for (final card in review.cards) {
    for (final revealed in [
      false,
      if (card == WrapCard.quiz || card == WrapCard.moneyType) true,
    ]) {
      final name = 'your-year-${card.name}${revealed ? '-revealed' : ''}';
      screenshot(name, (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              wrapStillProvider.overrideWithValue(true),
              wrapSoundOnProvider.overrideWithBuild((ref, _) async => false),
            ],
            child: shotApp(
              Scaffold(
                body: WrapStory(
                  review: review,
                  start: card,
                  revealed: revealed,
                ),
              ),
            ),
          ),
        );
        await snap(tester);
      });
    }
  }

  screenshot('your-year-share-sheet', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: shotApp(Scaffold(body: WrapShareSheet(review: review))),
      ),
    );
    await snap(tester);
  });
  for (final friend in [null, MoneyType.planner]) {
    screenshot('your-year-compare${friend == null ? '' : '-result'}', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          child: shotApp(
            WrapCompareScreen(
              review: review,
              theirs: friend == null
                  ? null
                  : YearCompareCard(
                      type: friend,
                      keptPercent: 31,
                      familyPercent: 6,
                      billPercent: 22,
                      weekendPercent: 18,
                      cashPercent: 12,
                      noSpendDays: 58,
                    ),
            ),
          ),
        ),
      );
      await snap(tester);
    });
  }
}
