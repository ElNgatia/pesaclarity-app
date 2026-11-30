import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/look/accent.dart';
import 'package:pesaclarity/src/features/look/application/look_providers.dart';
import 'package:pesaclarity/src/features/look/presentation/colour_page.dart';
import 'package:pesaclarity/src/features/security/data/secure_store.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';
import 'package:pesaclarity/src/theme/pesa_colors.dart';

import '../../helpers/fake_app_lock.dart';
import '../../helpers/test_app.dart';

int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;

/// Picks across the wheel, from pale to near black, strong and soft.
final _spread = [
  for (var h = 0.0; h < 360; h += 15)
    for (final s in [0.35, 1.0])
      for (var l = 0.05; l < 1; l += 0.1) hslToRgb((h: h, s: s, l: l)),
  0x000000,
  0xFFFFFF,
  0x808080,
];

void main() {
  test('every pick reads in all four themes', () {
    for (final pick in _spread) {
      final t = AppTheme.forAccent(pick);
      final hex = Accent.toHex(pick);
      for (final (theme, surfaces) in [
        (t.light, AccentSurfaces.light),
        (t.lightHighContrast, AccentSurfaces.light),
        (t.dark, AccentSurfaces.dark),
        (t.darkHighContrast, AccentSurfaces.dark),
      ]) {
        final link = _rgb(theme.extension<PesaColors>()!.link);
        final fill = _rgb(theme.colorScheme.primary);
        expect(
          Contrast.worst(link, surfaces),
          greaterThanOrEqualTo(4.5),
          reason: '$hex link, ${theme.brightness}',
        );
        expect(
          Contrast.ratio(fill, _rgb(theme.colorScheme.onPrimary)),
          greaterThanOrEqualTo(4.5),
          reason: '$hex white on the fill, ${theme.brightness}',
        );
      }
    }
  });

  test('colour codes: six hex digits, with or without #', () {
    expect(Accent.parseHex('#1D4ED8'), 0x1D4ED8);
    expect(Accent.parseHex('1d4ed8'), 0x1D4ED8);
    expect(Accent.parseHex(' #b04fc9 '), 0xB04FC9);
    for (final bad in [
      '',
      '#',
      '#12345',
      '#1D4ED80',
      '#GGGGGG',
      'blue',
      '##1D4ED8',
    ]) {
      expect(Accent.parseHex(bad), isNull, reason: bad);
    }
  });

  group('the line under the preview', () {
    test('a pick that reads needs no change', () {
      expect(
        AccentAdvice.shadeLine(0x1D4ED8, dark: false),
        matches(RegExp(r'^Text reads at \d+\.\d:1\. No change needed\.$')),
      );
    });

    test('a light pick is made darker in light', () {
      final shade = AccentShades.of(0xB04FC9).light;
      expect(
        AccentAdvice.shadeLine(0xB04FC9, dark: false),
        'Made darker from #B04FC9 to ${Accent.toHex(shade)} so text stays '
        'readable (${Contrast.label(Contrast.worst(shade, AccentSurfaces.light))}).',
      );
      expect(
        Contrast.worst(shade, AccentSurfaces.light),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('a dark pick is made lighter in dark', () {
      expect(
        AccentAdvice.shadeLine(0x0B1340, dark: true),
        startsWith('Made lighter from #0B1340 to #'),
      );
      expect(
        AccentAdvice.shadeLine(0x0B1340, dark: true),
        endsWith('so text stays readable (4.5:1).'),
      );
    });

    test('ratios round down, so 4.49 never shows as 4.5', () {
      expect(Contrast.label(4.49), '4.4:1');
      expect(Contrast.label(4.5), '4.5:1');
    });
  });

  group('the button fill in dark', () {
    test('a very dark pick is lightened until it stands out', () {
      for (final pick in [0x0B1340, 0x1D4ED8, 0x000000, 0x2A0A3A]) {
        final fill = AccentShades.of(pick).darkFill;
        expect(fill, isNot(pick));
        expect(
          Contrast.ratio(fill, AccentSurfaces.darkCard),
          greaterThanOrEqualTo(3),
          reason: Accent.toHex(pick),
        );
        expect(
          Contrast.ratio(fill, AccentSurfaces.white),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('a fill that already stands out is kept', () {
      expect(AccentShades.of(0x2563EB).darkFill, 0x2563EB);
    });

    test('a pale pick is darkened so white text reads on it', () {
      final fill = AccentShades.of(0xFDE68A).darkFill;
      expect(
        Contrast.ratio(fill, AccentSurfaces.white),
        greaterThanOrEqualTo(4.5),
      );
    });
  });

  test('a note for picks near the problem red or the warning amber', () {
    expect(AccentAdvice.nearNote(0xE11D48), contains('red for problems'));
    expect(AccentAdvice.nearNote(0xD97706), contains('amber for warnings'));
    // 20° and 15° either way.
    expect(
      AccentAdvice.nearNote(
        hslToRgb((h: AccentAdvice.errorHue + 25, s: 0.8, l: 0.4)),
      ),
      isNot(contains('red')),
    );
    expect(AccentAdvice.nearNote(0x1D4ED8), isNull);
    expect(AccentAdvice.nearNote(Accent.red), isNull);
    expect(AccentAdvice.nearNote(0x808080), isNull);
  });

  testAppWidgets('a colour code sets the accent at once', (tester) async {
    final db = openTestDatabase();
    final store = MemorySecureStore();
    tester.view.physicalSize = const Size(1080, 3000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          ...appLockOverrides(store: store),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const ColourPage()),
      ),
    );
    await settleFrames(tester);
    expect(find.textContaining('No change needed'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('colour-code')), '#e11d48');
    await settleFrames(tester);
    expect(find.byKey(const Key('colour-near-note')), findsOneWidget);
    expect(find.textContaining('Made darker from #E11D48 to'), findsOneWidget);
    final saved = jsonDecode(store.values[lookStartupKey]!) as Map;
    expect(saved['accent'], '#E11D48');
    // The preview's button is drawn in the safe shade.
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    final fill = Theme.of(tester.element(find.byWidget(button)))
        .colorScheme
        .primary;
    expect(_rgb(fill), AccentShades.of(0xE11D48).light);
  });
}
