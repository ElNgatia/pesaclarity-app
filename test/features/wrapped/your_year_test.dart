import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/domain/wrapped/money_type.dart';
import 'package:pesaclarity/src/domain/wrapped/year_compare.dart';
import 'package:pesaclarity/src/domain/wrapped/year_review.dart';
import 'package:pesaclarity/src/features/export/application/export_service.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrap_sounds.dart';
import 'package:pesaclarity/src/features/wrapped/application/wrapped_providers.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/wrap_compare_screen.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/wrap_share_sheet.dart';
import 'package:pesaclarity/src/features/wrapped/presentation/your_year_screen.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/test_app.dart';
import '../../helpers/year_review_sample.dart';
import '../app_status/app_status_fakes.dart';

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
          theme: AppTheme.light,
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

    while (find.text('Share my 2026').evaluate().isEmpty) {
      await _next(tester);
    }
    // The story's card is hidden.
    expect(find.text('a family member'), findsOneWidget);
    expect(find.text('Mum'), findsNothing);
    await tester.tap(find.text('Share my 2026'));
    await tester.pumpAndSettle();

    // The sheet: hidden by default, plain words and dots.
    expect(find.text('Hide amounts and names'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    final sheet = find.byType(WrapShareSheet);
    Finder inSheet(String text) =>
        find.descendant(of: sheet, matching: find.text(text));
    expect(inSheet('a supermarket'), findsNothing);
    expect(inSheet('the landlord'), findsOneWidget);
    expect(inSheet('Mum'), findsNothing);
    expect(inSheet('KES •••••'), findsWidgets);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(inSheet('Mum'), findsOneWidget);
    expect(inSheet('Rent paybill'), findsOneWidget);
    expect(inSheet('KES •••••'), findsNothing);
  });

  testWidgets('each share size draws and shares its own shape', (tester) async {
    final shared = <Uint8List>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shareYearCardProvider.overrideWithValue(
            (png, year) async => shared.add(png),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: WrapShareSheet(review: sampleYearReview())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final picture = find.byKey(const Key('share-picture'));
    for (final size in ShareSize.values) {
      await tester.tap(find.bySemanticsLabel(RegExp('^${size.label},')));
      await tester.pumpAndSettle();
      final drawn = tester.getSize(picture);
      expect(drawn.width / drawn.height, closeTo(size.aspectRatio, 0.01));
      await tester.ensureVisible(find.text('Share'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Share'));
        await tester.pump();
        for (var i = 0; i < 50 && shared.length <= size.index; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump();
        }
      });
      expect(shared, hasLength(size.index + 1));
      final png = ByteData.sublistView(shared.last);
      // A PNG's width and height sit at bytes 16 and 20 of its header.
      expect(png.getUint32(16), size.width);
      expect((png.getUint32(20) - size.height).abs(), lessThanOrEqualTo(1));
    }
  });

  testWidgets('sound is off until the speaker turns it on, and stays so', (
    tester,
  ) async {
    final settings = MemorySettings();
    final played = <WrapSound>[];
    Widget story({bool still = true}) => ProviderScope(
      overrides: [
        mainSettingsRepositoryProvider.overrideWithValue(settings),
        wrapStillProvider.overrideWithValue(still),
        wrapSoundPlayerProvider.overrideWithValue(_Player(played)),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: WrapStory(
            review: sampleYearReview(),
            start: WrapCard.moneyType,
          ),
        ),
      ),
    );
    await tester.pumpWidget(story());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn sound on'), findsOneWidget);
    expect(settings.values, isEmpty);

    // Off, a reveal is silent.
    await tester.tap(find.text('Tap to reveal'));
    await tester.pumpAndSettle();
    expect(played, isEmpty);

    await tester.tap(find.byTooltip('Turn sound on'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Turn sound off'), findsOneWidget);
    expect(settings.values[WrapSoundOnController.settingsKey], {'on': true});

    // Remembered the next time, and heard when the story moves.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(story(still: false));
    await tester.pump();
    await tester.pump();
    expect(find.byTooltip('Turn sound off'), findsOneWidget);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    expect(played, [WrapSound.reveal]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('compare reads a friend\'s year and turns away other codes', (
    tester,
  ) async {
    final scans = <String>[
      'pcshare-join:nope',
      const YearCompareCard(
        type: MoneyType.planner,
        keptPercent: 30,
        familyPercent: 5,
        billPercent: 20,
        weekendPercent: 45,
        cashPercent: 10,
        noSpendDays: 60,
      ).encode(),
    ];
    final review = sampleYearReview();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          wrapCompareScanProvider.overrideWithValue(
            (context) async => scans.removeAt(0),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: WrapCompareScreen(review: review),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan their code'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('compare-problem')), findsOneWidget);
    expect(find.byKey(const Key('compare-title')), findsNothing);
    await tester.tap(find.text('Scan their code'));
    await tester.pumpAndSettle();
    expect(
      find.text('${review.now.moneyType.type.label} meets The Planner'),
      findsOneWidget,
    );
    expect(find.byKey(const Key('compare-problem')), findsNothing);
  });
}

class _Player implements WrapSoundPlayer {
  _Player(this.played);

  final List<WrapSound> played;

  @override
  Future<void> play(WrapSound sound) async => played.add(sound);
}

class _NoSharer implements FileSharer {
  @override
  Future<void> share(file, {required String mimeType, String? subject}) async {}
}
