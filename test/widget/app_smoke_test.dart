import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/config/flavor.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';

import '../helpers/fake_auth.dart';
import '../helpers/test_app.dart';

void main() {
  testAppWidgets('starts in onboarding and reaches Home', (tester) async {
    await pumpApp(tester, db: openTestDatabase());

    expect(find.text('Know what you can spend today.'), findsOneWidget);
    expect(find.text('Continue with Google'), findsNothing);

    await finishOnboarding(tester);

    expect(find.text('Safe to spend today'), findsOneWidget);
    expect(find.byType(PillNavigationBar), findsOneWidget);
    // Content fades out above the bar rather than being cut off; on
    // Android the bar stays solid and the title stays in the page.
    expect(tester.getSize(find.byType(TabBarFade)).height, TabBarFade.height);
    expect(
      find.descendant(
        of: find.byType(PillNavigationBar),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(find.byType(CollapsingTabTitle), findsNothing);
    // With no accounts or transactions yet, Home has no index or forecast.
    expect(find.text('Financial Health Index'), findsNothing);
    expect(find.textContaining('By month-end'), findsNothing);
  });

  testAppWidgets('offers Google sign-in only in the play flavour', (
    tester,
  ) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      flavor: AppFlavor.play,
      google: FakeGoogleIdTokenSource(),
    );
    expect(find.text('Continue with Google'), findsOneWidget);
  });

  testAppWidgets('switches between the five tabs', (tester) async {
    await pumpApp(tester, db: openTestDatabase());
    await finishOnboarding(tester);

    const tabs = {
      'Activity': 'Search payee, amount, note',
      'Plan': 'Planned of expected income',
      'Goals': 'Saving for',
      'Insights': 'Your insights show here',
      'Home': 'Safe to spend today',
    };
    for (final MapEntry(key: label, value: question) in tabs.entries) {
      await tester.tap(
        find.descendant(
          of: find.byType(PillNavigationBar),
          matching: find.text(label),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(question), findsOneWidget, reason: label);
    }
  });

  testAppWidgets('opens Debts from Goals and Profile from Home', (
    tester,
  ) async {
    await pumpApp(tester, db: openTestDatabase());
    await finishOnboarding(tester);

    await tester.tap(find.byTooltip('Profile'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Profile'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(PillNavigationBar),
        matching: find.text('Goals'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('See debts'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Debts'), findsOneWidget);
  });
}
