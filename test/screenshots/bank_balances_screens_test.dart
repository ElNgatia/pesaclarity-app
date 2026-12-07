// Banks whose messages carry no balance, for the accessibility check
// (tool/accessibility.sh): Balances with a bank of unknown balance, the
// question for it, Still right? and money waiting for the bank's message;
// Set it on that bank; and the first-scan question. Each at every text
// size, in light and dark. Not marketing screenshots, so
// tool/screenshots.sh skips them. Made-up banks and amounts.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/balances/presentation/balances_screen.dart';
import 'package:pesaclarity/src/features/currency/application/currency_controller.dart';
import 'package:pesaclarity/src/features/onboarding/presentation/bank_balances_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../domain/fixtures.dart';
import '../features/balances/bank_balances_seed.dart';
import '../helpers/fake_app_lock.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

/// Saturday 14 November 2026, 10:00 in Nairobi.
final _now = eat(2026, 11, 14, 10);

Future<SeededBanks> _pump(WidgetTester tester, Widget screen) async {
  final db = openTestDatabase();
  final ids = (await tester.runAsync(() => seedBanks(db)))!;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        personalDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => _now),
        deviceRegionProvider.overrideWithValue('KE'),
        activeSpaceProvider.overrideWithValue(Space.personal),
        ...appLockOverrides(),
      ],
      child: shotApp(screen),
    ),
  );
  await settleFrames(tester);
  await tester.pumpAndSettle();
  return ids;
}

void main() {
  if (!checkAccessibility) return;
  screenshot('bank-balances', (tester) async {
    final ids = await _pump(tester, const BalancesScreen());
    await snap(tester);

    final setIt = find.byKey(Key('balance-set-it-${ids.kcb}'));
    await tester.scrollUntilVisible(
      setIt,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(setIt);
    await settleFrames(tester);
    await tester.pumpAndSettle();
    await snap(tester, variant: 'set-it');
  });

  screenshot('bank-balances-first-scan', (tester) async {
    await _pump(tester, const BankBalancesScreen());
    await snap(tester);
  });
}
