// "Your year" for the marketing screenshots and the accessibility check:
// every card of a made-up person's year, with a business (README,
// Screenshots).
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrapped_providers.dart';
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
            overrides: [wrapStillProvider.overrideWithValue(true)],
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
}
