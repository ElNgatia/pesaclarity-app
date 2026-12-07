import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/goals/savings_goal.dart';
import 'package:pesaclarity/src/features/goals/application/goal_mini_bar_providers.dart';
import 'package:pesaclarity/src/features/goals/presentation/goal_mini_bar.dart';
import 'package:pesaclarity/src/features/insights/application/patterns_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../domain/fixtures.dart';
import '../app_status/app_status_fakes.dart';

SavingsGoal _goal(int id, String name) =>
    SavingsGoal(id: id, name: name, targetMinor: kes(50000));

final _bar = find.byKey(const Key('goal-mini-bar'));

void main() {
  late MemorySettings settings;

  setUp(() => settings = MemorySettings());

  /// A fresh app (a new provider scope) with [goal] leading.
  Future<void> pump(WidgetTester tester, SavingsGoal goal) async {
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          appSettingsRepositoryProvider.overrideWithValue(settings),
          leadGoalProvider.overrideWith((ref) async => goal),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: Column(children: [GoalMiniBarShowAgain()]),
            bottomNavigationBar: GoalMiniBar(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('closing the goal bar hides it, and it stays hidden', (
    tester,
  ) async {
    final fund = _goal(1, 'Emergency fund');
    await pump(tester, fund);
    expect(find.text('Goal · Emergency fund · 0%'), findsOneWidget);

    await tester.tap(find.byKey(const Key('goal-mini-bar-close')));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);
    expect(settings.values[GoalMiniBarHiddenController.settingsKey], {
      'goalId': 1,
    });

    // Rebuilt from scratch, as after a restart: still hidden.
    await pump(tester, fund);
    expect(_bar, findsNothing);

    // Goals can put it back.
    await tester.tap(find.byKey(const Key('goal-mini-bar-show')));
    await tester.pumpAndSettle();
    expect(_bar, findsOneWidget);
    await pump(tester, fund);
    expect(_bar, findsOneWidget);
  });

  testWidgets('a swipe hides it; a new goal out in front brings it back', (
    tester,
  ) async {
    await pump(tester, _goal(1, 'Emergency fund'));
    await tester.drag(_bar, const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(_bar, findsNothing);

    await pump(tester, _goal(1, 'Emergency fund'));
    expect(_bar, findsNothing);

    await pump(tester, _goal(2, 'New laptop'));
    expect(find.text('Goal · New laptop · 0%'), findsOneWidget);
  });
}
