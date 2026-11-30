import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/app.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/domain/look/accent.dart';
import 'package:pesaclarity/src/domain/look/look_settings.dart';
import 'package:pesaclarity/src/features/look/application/look_providers.dart';
import 'package:pesaclarity/src/features/security/data/secure_store.dart';
import 'package:pesaclarity/src/features/security/domain/lock_settings.dart';
import 'package:pesaclarity/src/features/security/presentation/lock_screen.dart';
import 'package:pesaclarity/src/features/sms/data/sms_source.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';
import 'package:pesaclarity/src/theme/brand_tokens.dart';
import 'package:pesaclarity/src/theme/pesa_colors.dart';

import '../../helpers/fake_app_lock.dart';
import '../../helpers/fake_sms_source.dart';
import '../../helpers/test_app.dart';

int _rgb(Color c) => c.toARGB32() & 0xFFFFFF;

double _ratio(Color a, Color b) => Contrast.ratio(_rgb(a), _rgb(b));

/// Each theme with the surfaces text sits on in it.
Map<String, (ThemeData, List<Color>)> _themes(int accent) {
  final t = AppTheme.forAccent(accent);
  const light = [BrandTokens.background, BrandTokens.surface];
  const dark = [
    BrandTokens.darkBackground,
    BrandTokens.darkSurface,
    BrandTokens.darkField,
    BrandTokens.darkFloating,
  ];
  return {
    'light': (t.light, light),
    'dark': (t.dark, dark),
    'light high contrast': (t.lightHighContrast, light),
    'dark high contrast': (
      t.darkHighContrast,
      [...dark, BrandTokens.darkHcBackground],
    ),
  };
}

void main() {
  group('the accent is kept as a colour code', () {
    test('every preset and a custom colour read back', () {
      for (final rgb in [...AccentPreset.values.map((p) => p.rgb), 0xB04FC9]) {
        final look = LookSettings(accent: rgb, theme: ThemeChoice.dark);
        final json = look.toJson();
        expect(json['accent'], Accent.toHex(rgb));
        final back = LookSettings.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, Object?>,
        );
        expect(back.accent, rgb);
        expect(back.theme, ThemeChoice.dark);
      }
      expect(Accent.toHex(0x1D4ED8), '#1D4ED8');
      expect(Accent.toHex(0x00000A), '#00000A');
    });

    test('settings saved before there was a colour read as red', () {
      expect(LookSettings.fromJson(null).accent, Accent.red);
      expect(
        LookSettings.fromJson(const {'theme': 'dark', 'fields': 'boxed'})
            .accent,
        Accent.red,
      );
      expect(
        LookSettings.fromJson(const {'accent': 'pink'}).accent,
        Accent.red,
      );
      expect(const LookSettings().accentLabel, 'Red');
      expect(const LookSettings(accent: 0xB04FC9).accentLabel, '#B04FC9');
    });
  });

  group('each preset reads in all four themes', () {
    for (final preset in AccentPreset.values) {
      for (final MapEntry(key: name, value: (theme, surfaces)) in _themes(
        preset.rgb,
      ).entries) {
        test('${preset.label}, $name', () {
          final scheme = theme.colorScheme;
          final link = theme.extension<PesaColors>()!.link;
          // White on the main button.
          expect(
            _ratio(scheme.primary, scheme.onPrimary),
            greaterThanOrEqualTo(4.5),
          );
          // Links and chosen options on every surface they sit on.
          for (final s in surfaces) {
            expect(_ratio(link, s), greaterThanOrEqualTo(4.5), reason: '$s');
          }
          if (theme.brightness == Brightness.light) {
            // In light the fill is the link colour.
            expect(link, scheme.primary);
          } else if (preset != AccentPreset.red) {
            // The fill stands out from a dark card.
            expect(
              _ratio(scheme.primary, BrandTokens.darkSurface),
              greaterThanOrEqualTo(3),
            );
          }
        });
      }
    }

    test('red is the brand red as it was', () {
      final t = AppTheme.forAccent(Accent.red);
      expect(t.light.colorScheme.primary, AppTheme.light.colorScheme.primary);
      expect(t.dark.colorScheme.primary, BrandTokens.darkBrand);
      expect(t.dark.extension<PesaColors>()!.link, BrandTokens.darkBrandLink);
      expect(t.light.extension<PesaColors>()!.link, BrandTokens.brandLink);
    });
  });

  test('problems stay red whatever the accent', () {
    for (final preset in AccentPreset.values) {
      final t = AppTheme.forAccent(preset.rgb);
      for (final (theme, base) in [
        (t.light, AppTheme.light),
        (t.dark, AppTheme.dark),
        (t.lightHighContrast, AppTheme.lightHighContrast),
        (t.darkHighContrast, AppTheme.darkHighContrast),
      ]) {
        expect(theme.colorScheme.error, base.colorScheme.error);
        expect(
          theme.extension<PesaColors>()!.danger,
          base.extension<PesaColors>()!.danger,
        );
        expect(theme.extension<PesaColors>()!.danger, BrandTokens.danger);
      }
    }
  });

  testAppWidgets('the lock screen uses the accent before unlock', (
    tester,
  ) async {
    final db = openTestDatabase();
    final store = MemorySecureStore();
    const blue = LookSettings(theme: ThemeChoice.light, accent: 0x1D4ED8);
    await tester.runAsync(() async {
      await DriftOnboardingRepository(db).markComplete();
      final vault = testKeyVault(store);
      final key = await vault.readOrCreateOpenKey();
      await vault.setPin('246810', key);
      await vault.writeSettings(const LockSettings(pinSet: true));
      await store.write(lookStartupKey, jsonEncode(blue.toJson()));
    });
    final look = await tester.runAsync(() => readStartupLook(store));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...appLockOverrides(store: store),
          appDatabaseProvider.overrideWithValue(db),
          smsSourceProvider.overrideWithValue(FakeSmsSource()),
          startupLookProvider.overrideWithValue(look!),
        ],
        child: const PesaClarityApp(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LockScreen), findsOneWidget);
    final theme = Theme.of(tester.element(find.byType(LockScreen)));
    expect(theme.colorScheme.primary, const Color(0xFF1D4ED8));
    expect(theme.extension<PesaColors>()!.link, const Color(0xFF1D4ED8));
    expect(theme.colorScheme.error, BrandTokens.dangerText);
  });
}
