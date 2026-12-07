import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/goals/savings_goal.dart';
import 'package:pesaclarity/src/domain/reader/rule_reader.dart';
import 'package:pesaclarity/src/features/balances/presentation/balances_screen.dart';
import 'package:pesaclarity/src/features/goals/presentation/goal_mini_bar.dart';
import 'package:pesaclarity/src/features/insights/application/patterns_providers.dart';
import 'package:pesaclarity/src/features/review/application/review_providers.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../domain/fixtures.dart';
import '../../helpers/test_app.dart';
import '../app_status/app_status_fakes.dart';
import 'balances_harness.dart';

void main() {
  late AppDatabase db;

  setUp(() async {
    db = openTestDatabase();
    await seedScenario(db);
  });

  testAppWidgets('on iPhone the last Balances button scrolls clear of the '
      'goal bar, the tabs and the round button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    // An iPhone: 390 x 844 with a home indicator.
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3
      ..padding = const FakeViewPadding(top: 141, bottom: 102);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appSettingsRepositoryProvider.overrideWithValue(MemorySettings()),
        clockProvider.overrideWithValue(() => scenarioNow),
        messageReaderProvider.overrideWith(
          (ref) async => const RuleMessageReader(),
        ),
        leadGoalProvider.overrideWith(
          (ref) async => SavingsGoal(
            id: 1,
            name: 'Emergency fund',
            targetMinor: kes(50000),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    var checking = false;
    // The shell's foot as AppShell lays it out on iPhone: the content runs
    // on under the goal bar, the tabs and the round button.
    final router = GoRouter(
      initialLocation: AppRoutes.balances,
      routes: [
        ShellRoute(
          builder: (context, _, child) => Scaffold(
            extendBody: true,
            body: child,
            bottomNavigationBar: SafeArea(
              minimum: const EdgeInsets.fromLTRB(21, 0, 21, 21),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const GoalMiniBar(),
                  Row(
                    children: [
                      Expanded(
                        child: PillNavigationBar(
                          destinations: personalTabs,
                          selectedIndex: 0,
                          glass: true,
                          onSelected: (_) {},
                        ),
                      ),
                      const SizedBox(width: 12),
                      FloatingActionButton(
                        onPressed: () {},
                        child: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          routes: [
            GoRoute(
              path: AppRoutes.balances,
              builder: (_, _) => const BalancesScreen(),
              routes: [
                GoRoute(
                  path: 'check',
                  builder: (_, _) {
                    checking = true;
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await settle(tester);
    final bar = find.byKey(const Key('goal-mini-bar'));
    expect(bar, findsOneWidget);

    final addAccount = find.byKey(const Key('balances-add-account'));
    await tester.scrollUntilVisible(
      addAccount,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // To the very end, as far as the list goes.
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();

    final barTop = tester.getTopLeft(bar).dy;
    for (final key in ['balances-check-all', 'balances-add-account']) {
      final button = find.byKey(Key(key));
      expect(tester.getBottomLeft(button).dy, lessThanOrEqualTo(barTop));
      expect(button.hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('balances-check-all')));
    await settle(tester);
    expect(checking, isTrue);
  });
}
