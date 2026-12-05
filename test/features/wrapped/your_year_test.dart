import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';
import 'package:pesaclarity/src/features/export/application/export_service.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrapped_providers.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/your_year_screen.dart';

import '../../helpers/test_app.dart';
import '../../helpers/year_review_sample.dart';

List<Override> _wrapOverrides(CalendarDate today, {List<int>? years}) => [
  wrapStillProvider.overrideWithValue(true),
  wrapTodayProvider.overrideWithValue(today),
  yearReviewProvider.overrideWith(
    (ref, year) async => sampleYearReview(year: year, today: today),
  ),
  yearsWithDataProvider.overrideWith((ref) async => years ?? [today.year]),
];

Future<void> _next(WidgetTester tester) async {
  await tester.tap(find.text('Next'));
  await tester.pumpAndSettle();
}

void main() {
  testAppWidgets('opens by itself once on the first open in December', (
    tester,
  ) async {
    final db = openTestDatabase();
    final today = CalendarDate(2026, 12, 5);
    await pumpApp(
      tester,
      db: db,
      yourYearOpens: true,
      overrides: _wrapOverrides(today),
    );
    expect(find.textContaining('Hey Amani'), findsNothing);
    await finishOnboarding(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Hey Amani'), findsOneWidget);

    // Closed, it does not open again, but Home's card replays it.
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hey Amani'), findsNothing);
    await pumpApp(
      tester,
      db: db,
      yourYearOpens: true,
      overrides: _wrapOverrides(today),
    );
    expect(find.textContaining('Hey Amani'), findsNothing);
    await tapText(tester, 'Your 2026');
    expect(find.textContaining('Hey Amani'), findsOneWidget);
  });

  testAppWidgets('does not open or show on Home in November', (tester) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      yourYearOpens: true,
      overrides: _wrapOverrides(CalendarDate(2026, 11, 20)),
    );
    await finishOnboarding(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('Hey Amani'), findsNothing);
    expect(find.text('Your 2026'), findsNothing);
  });

  testAppWidgets('replays any past year from Your years', (tester) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      overrides: _wrapOverrides(CalendarDate(2026, 6, 10), years: [2026, 2025]),
    );
    await finishOnboarding(tester);
    await tapText(tester, 'Insights');
    await tapText(tester, 'Your years');
    expect(find.text('Your 2026 so far'), findsOneWidget);
    await tapText(tester, 'Your 2025');
    expect(find.textContaining('2025 was a lot.'), findsOneWidget);
  });

  testWidgets('quiz, flip and the share card', (tester) async {
    final review = sampleYearReview(businesses: [sampleBusinessYear()]);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fileSharerProvider.overrideWithValue(_NoSharer()),
          wrapStillProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          home: Scaffold(body: WrapStory(review: review)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(review.cards, contains(WrapCard.business));
    await _next(tester);

    // The quiz waits for an answer.
    expect(find.text('Which month did you spend the most?'), findsOneWidget);
    expect(find.text('Next'), findsNothing);
    await tester.tap(find.text('January'));
    await tester.pumpAndSettle();
    expect(find.textContaining('it was April'), findsOneWidget);
    await _next(tester);
    await _next(tester);

    // The money type waits for the flip.
    expect(find.text('Tap to reveal'), findsOneWidget);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pumpAndSettle();
    expect(find.text(review.now.moneyType.type.label), findsOneWidget);

    while (find.text('Hide amounts and names').evaluate().isEmpty) {
      await _next(tester);
    }
    // Hidden by default: plain words and dots.
    expect(find.text('a supermarket'), findsNothing);
    expect(find.text('the landlord'), findsOneWidget);
    expect(find.text('a family member'), findsOneWidget);
    expect(find.text('Mum'), findsNothing);
    expect(find.text('KES •••••'), findsWidgets);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('Mum'), findsOneWidget);
    expect(find.text('Rent paybill'), findsOneWidget);
    expect(find.text('KES •••••'), findsNothing);
  });
}

class _NoSharer implements FileSharer {
  @override
  Future<void> share(file, {required String mimeType, String? subject}) async {}
}
