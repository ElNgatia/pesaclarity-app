import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/app.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/features/ask/application/ask_providers.dart';
import 'package:pesaclarity/src/features/ask/model/ask_model_controller.dart';
import 'package:pesaclarity/src/routing/app_router.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';
import 'package:pesaclarity/src/shared/widgets/figures.dart';
import 'package:pesaclarity/src/shared/widgets/hero_figure_card.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../features/balances/balances_harness.dart' as balances;
import '../helpers/app_fonts.dart';
import '../helpers/test_app.dart';
import '../helpers/whole_words.dart';
import '../screenshots/personal_records.dart';

// A 360-wide phone, at the usual text size and at the largest: nothing
// overflows, no money figure is cut or scrolled out of view, no title or
// label ends in "...", no word is drawn across two lines, and every button
// has a name. An overflow reports a Flutter error, which fails the test.

/// A phone 360 wide, tall enough to lay out a whole screen at once, at
/// [scale] times the text size, with the app's own fonts so text takes the
/// widths it takes on a phone.
Future<void> _phone(WidgetTester tester, double scale) async {
  await tester.runAsync(loadAppFonts);
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 2;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// 360 × 3000.
const _size = Size(720, 6000);

/// The made-up salaried person's records, at Home.
Future<void> _personal(WidgetTester tester, double scale) async {
  await _phone(tester, scale);
  final db = openTestDatabase();
  await tester.runAsync(() async {
    await PersonalRecords(db).seed();
    await DriftOnboardingRepository(db).markComplete();
  });
  await pumpApp(
    tester,
    db: db,
    overrides: [
      clockProvider.overrideWithValue(() => personalNow),
      askReaderRuntimeOpenerProvider.overrideWithValue(null),
      askWriterRuntimeOpenerProvider.overrideWithValue(null),
      askModelGeneratorProvider.overrideWithValue(null),
    ],
  );
  await settleFrames(tester);
}

Future<void> _go(WidgetTester tester, String location) async {
  ProviderScope.containerOf(tester.element(find.byType(PesaClarityApp)))
      .read(appRouterProvider)
      .go(location);
  await settleFrames(tester);
}

/// The text of [finder]'s paragraphs, each as laid out.
Iterable<RenderParagraph> _paragraphs(Finder finder) => find
    .descendant(of: finder, matching: find.byType(RichText))
    .evaluate()
    .map((e) => e.renderObject! as RenderParagraph);

/// What is on screen is whole: no overflow, no money figure scrolling
/// sideways, no app bar title cut, no word broken across lines.
void _expectWhole(WidgetTester tester) {
  expect(tester.takeException(), isNull);
  expect(
    find.descendant(
      of: find.byType(FigureText).hitTestable(),
      matching: find.byType(SingleChildScrollView),
    ),
    findsNothing,
    reason: 'a money figure is cut',
  );
  for (final title in _paragraphs(find.byType(AppBar).hitTestable())) {
    expect(
      title.didExceedMaxLines,
      isFalse,
      reason: '"${title.text.toPlainText()}" is cut',
    );
  }
  for (final text in _paragraphs(find.byType(Scaffold).hitTestable())) {
    expect(brokenWords(text), isEmpty, reason: text.text.toPlainText());
  }
}

void main() {
  for (final scale in [1.0, 2.0]) {
    testAppWidgets('Home at ${scale}x text on a narrow phone', (tester) async {
      await _personal(tester, scale);
      expect(find.byKey(const Key('home-in-out')), findsOneWidget);
      _expectWhole(tester);
      // The Ask bar's label is whole too.
      for (final label in _paragraphs(find.byKey(const Key('ask-bar')))) {
        expect(
          label.didExceedMaxLines,
          isFalse,
          reason: '"${label.text.toPlainText()}" is cut',
        );
      }
    });
  }

  testAppWidgets('Payees and Import a statement at 2x on a narrow phone', (
    tester,
  ) async {
    await _personal(tester, 2);
    await _go(tester, AppRoutes.payees);
    expect(find.text('Payees').hitTestable(), findsOneWidget);
    _expectWhole(tester);
    await _go(tester, AppRoutes.importStatement);
    expect(find.text('Import a statement').hitTestable(), findsOneWidget);
    _expectWhole(tester);
  });

  testAppWidgets('Financial health rows are buttons with names', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _personal(tester, 1);
    await _go(tester, AppRoutes.insights);
    expect(find.text('Financial Health Index'), findsOneWidget);
    for (final name in ['Spend', 'Save', 'Borrow', 'Plan']) {
      expect(
        find.semantics.byPredicate((node) {
          final data = node.getSemanticsData();
          return data.hasAction(SemanticsAction.tap) &&
              data.label.startsWith(name) &&
              data.label.contains('of 25');
        }),
        findsOne,
        reason: name,
      );
    }
    semantics.dispose();
  });

  testAppWidgets('the lead card keeps its figure whole at 2x', (tester) async {
    await _phone(tester, 2);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(20),
              child: HeroFigureCard(
                label: 'Safe to spend today',
                figure: 'KES 2,266.80',
                caption: 'About KES 2,266 a day for 7 days',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('KES 2,266.80'), findsOneWidget);
    _expectWhole(tester);
  });

  group('the balance check and a message to check', () {
    late AppDatabase db;
    setUp(() => db = openTestDatabase());

    testAppWidgets('fit at 2x on a narrow phone', (tester) async {
      await tester.runAsync(() => balances.seedScenario(db));
      await _phone(tester, 2);
      await balances.pumpBalances(
        tester,
        db,
        AppRoutes.balanceCheck,
        size: _size,
        ratio: 2,
      );
      await tester.tap(find.byKey(const Key('balance-check-fix-all')));
      await balances.settle(tester);
      expect(find.text('Every message agrees'), findsWidgets);
      _expectWhole(tester);

      final item = (await tester.runAsync(
        () => db.select(db.reviewItems).get(),
      ))!.first;
      await balances.pumpBalances(
        tester,
        db,
        AppRoutes.reviewMessage(item.id),
        size: _size,
        ratio: 2,
      );
      expect(find.text('Check this message'), findsOneWidget);
      _expectWhole(tester);
    });
  });
}
