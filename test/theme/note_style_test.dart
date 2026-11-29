import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';
import 'package:pesaclarity/src/shared/widgets/states.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';
import 'package:pesaclarity/src/theme/brand_tokens.dart';
import 'package:pesaclarity/src/theme/layout.dart';
import 'package:pesaclarity/src/theme/pesa_colors.dart';

import '../helpers/app_fonts.dart';
import '../helpers/test_app.dart';

/// The note at the foot of the screen ("Balance set.", "Use Snacks for all
/// PENDO CAFE transactions?") looks like the rest of the app, from the
/// theme alone: a card with body text and a button in the text colour,
/// floating at the screen's side margins clear of the tab bar and the round
/// add button, in light and dark, on Android and iPhone.
void main() {
  // The app's own fonts, so words take the room they take on a phone.
  setUpAll(loadAppFonts);

  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  const offer = 'Use Snacks for all PENDO CAFE transactions?';

  group('the theme draws a note as a card', () {
    for (final (name, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
      ('light high contrast', AppTheme.lightHighContrast),
      ('dark high contrast', AppTheme.darkHighContrast),
    ]) {
      test(name, () {
        final note = theme.snackBarTheme;
        final scheme = theme.colorScheme;
        final colors = theme.extension<PesaColors>()!;
        expect(note.behavior, SnackBarBehavior.floating);
        // A card's surface, edge and corners, and no shadow, as a card.
        expect(note.backgroundColor, scheme.surface);
        expect(note.backgroundColor, theme.cardTheme.color);
        expect(note.elevation, 0);
        expect(note.shape, theme.cardTheme.shape);
        final shape = note.shape! as RoundedRectangleBorder;
        expect(
          shape.borderRadius,
          BorderRadius.circular(BrandTokens.cardRadius),
        );
        expect(shape.side.color, colors.border);
        expect(shape.side.width, 1);
        expect(
          note.insetPadding!.left,
          Layout.gutter,
          reason: "the screen's side margins",
        );
        expect(note.insetPadding!.right, Layout.gutter);
        // Body text in the text colour; the button in the text colour, not
        // red.
        final body = theme.textTheme.bodyMedium!;
        final words = note.contentTextStyle!;
        expect(words.fontFamily, body.fontFamily);
        expect(words.fontSize, body.fontSize);
        expect(words.fontWeight, body.fontWeight);
        expect(words.height, body.height);
        expect(words.color, scheme.onSurface);
        expect(note.actionTextColor, scheme.onSurface);
        expect(note.actionTextColor, isNot(colors.link));
        expect(note.actionTextColor, isNot(scheme.primary));
        for (final (what, ink) in [
          ('words', scheme.onSurface),
          ('button', note.actionTextColor!),
          ('a problem', scheme.error),
        ]) {
          expect(
            contrast(ink, scheme.surface),
            greaterThanOrEqualTo(4.5),
            reason: '$what on the note',
          );
        }
      });
    }
  });

  for (final dark in [false, true]) {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      final look = '${dark ? 'dark' : 'light'}, ${platform.name}';
      testWidgets(
        'in the app ($look): a card above the tab bar and the add button',
        (tester) async {
          await _pumpHome(tester, dark: dark, iPhone: platform.isIOS);
          final theme = Theme.of(tester.element(find.byType(AppShell)));
          expect(theme.brightness, dark ? Brightness.dark : Brightness.light);
          final scheme = theme.colorScheme;

          await _show(
            tester,
            SnackBar(
              content: const Text(offer),
              action: SnackBarAction(label: 'Use for all', onPressed: () {}),
            ),
          );

          final card = tester.widget<Material>(_noteMaterial);
          expect(card.color, scheme.surface);
          expect(card.elevation, 0);
          expect(card.shape, theme.cardTheme.shape);

          final words = _style(tester, offer);
          expect(words.color, scheme.onSurface);
          expect(words.fontSize, theme.textTheme.bodyMedium!.fontSize);
          expect(words.fontFamily, BrandTokens.bodyFont);

          final button = find.widgetWithText(TextButton, 'Use for all');
          final action = _style(tester, 'Use for all');
          expect(action.color, scheme.onSurface);
          expect(action.fontWeight, theme.textTheme.labelLarge!.fontWeight);
          // Readable as drawn: before, dark drew white on a light grey note.
          for (final ink in [words.color!, action.color!]) {
            expect(contrast(ink, card.color!), greaterThanOrEqualTo(4.5));
          }
          expect(
            tester.getSize(button).height,
            greaterThanOrEqualTo(Layout.minTouch),
          );

          // At the screen's side margins, and clear of the tab bar and the
          // round add button below it.
          final note = tester.getRect(_noteMaterial);
          final width =
              tester.view.physicalSize.width / tester.view.devicePixelRatio;
          expect(note.left, Layout.gutter);
          expect(note.right, width - Layout.gutter);
          final bar = tester.getRect(find.byType(PillNavigationBar));
          final add = tester.getRect(find.byKey(const Key('home-add')));
          expect(note.bottom, lessThanOrEqualTo(bar.top - Layout.cardGap));
          expect(note.bottom, lessThanOrEqualTo(add.top));
          expect(note.overlaps(bar), isFalse);
          expect(note.overlaps(add), isFalse);
          expect(tester.takeException(), isNull);

          // A note about a problem says it in the red the screens use.
          await _show(
            tester,
            const SnackBar(
              content: ProblemNote('The export was not made. Try again.'),
            ),
          );
          final problem = _style(tester, 'The export was not made. Try again.');
          expect(problem.color, scheme.error);
          expect(problem.fontSize, theme.textTheme.bodyMedium!.fontSize);
          expect(tester.widget<Material>(_noteMaterial).color, scheme.surface);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(Duration.zero);
        },
        variant: TargetPlatformVariant.only(platform),
      );
    }
  }

  testAppWidgets('at the largest text size no word of a note is cut', (
    tester,
  ) async {
    await _pumpHome(tester, dark: false, iPhone: false, scale: 2);
    await _show(
      tester,
      SnackBar(
        content: const Text(offer),
        action: SnackBarAction(label: 'Use for all', onPressed: () {}),
      ),
    );

    expect(tester.takeException(), isNull, reason: 'nothing overflows');
    final words = tester.renderObject<RenderParagraph>(find.text(offer));
    expect(words.didExceedMaxLines, isFalse);
    final note = tester.getRect(_noteMaterial);
    final wordsRect = tester.getRect(find.text(offer));
    expect(note.contains(wordsRect.topLeft), isTrue);
    expect(note.contains(wordsRect.bottomRight), isTrue);
    // The button stays whole, inside the note, and big enough to tap.
    final button = find.widgetWithText(TextButton, 'Use for all');
    final label = tester.renderObject<RenderParagraph>(
      find.text('Use for all'),
    );
    expect(label.didExceedMaxLines, isFalse);
    expect(
      label.size.width,
      greaterThanOrEqualTo(label.getMaxIntrinsicWidth(double.infinity) - 0.5),
    );
    final tap = tester.getRect(button);
    expect(tap.height, greaterThanOrEqualTo(Layout.minTouch));
    expect(tap.right, lessThanOrEqualTo(note.right));
    expect(
      note.bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(PillNavigationBar)).top),
    );
  });
}

final _noteMaterial = find
    .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
    .first;

/// The style [text] is drawn in.
TextStyle _style(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.text(text)).text.style!;

/// A 360-wide phone at Home, set up, in [dark] or light, at [scale] text.
Future<void> _pumpHome(
  WidgetTester tester, {
  required bool dark,
  required bool iPhone,
  double scale = 1,
}) async {
  tester.view.physicalSize = const Size(720, 1480);
  tester.view.devicePixelRatio = 2;
  // The status bar, and an iPhone's home indicator at the foot.
  final padding = FakeViewPadding(top: 48, bottom: iPhone ? 68 : 0);
  tester.view.padding = padding;
  tester.view.viewPadding = padding;
  tester.platformDispatcher.platformBrightnessTestValue = dark
      ? Brightness.dark
      : Brightness.light;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final db = openTestDatabase();
  await tester.runAsync(() => DriftOnboardingRepository(db).markComplete());
  await pumpApp(tester, db: db);
  expect(find.byType(AppShell), findsOneWidget);
}

/// Shows [note] from the tab screens, as a screen's own note shows.
Future<void> _show(WidgetTester tester, SnackBar note) async {
  ScaffoldMessenger.of(tester.element(find.byType(PillNavigationBar)))
    ..hideCurrentSnackBar()
    ..showSnackBar(note);
  await tester.pumpAndSettle();
}

extension on TargetPlatform {
  bool get isIOS => this == TargetPlatform.iOS;
}
