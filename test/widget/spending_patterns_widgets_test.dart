// "Your week", "For you", "On repeat", the goal bar, search suggestions,
// swipe to sort and pressed buttons. Every name and amount is made up.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/goals/savings_goal.dart';
import 'package:pesaclarity/src/domain/insights/spending_patterns.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/activity/presentation/search_suggestions.dart';
import 'package:pesaclarity/src/features/goals/presentation/goal_mini_bar.dart';
import 'package:pesaclarity/src/features/home/application/upcoming_bills_provider.dart';
import 'package:pesaclarity/src/features/home/presentation/pattern_cards.dart';
import 'package:pesaclarity/src/features/insights/application/patterns_providers.dart';
import 'package:pesaclarity/src/features/insights/presentation/on_repeat_card.dart';
import 'package:pesaclarity/src/shared/widgets/marks.dart';
import 'package:pesaclarity/src/shared/widgets/pressable.dart';
import 'package:pesaclarity/src/shared/widgets/swipe_to_sort.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

/// Monday 7 December 2026.
final _now = eat(2026, 12, 7, 9);

final _goal = SavingsGoal(
  id: 1,
  name: 'Emergency fund',
  targetMinor: kes(50000),
  savedMinor: kes(31000),
);

List<Override> _overrides({bool withGoal = true}) => [
  appDatabaseProvider.overrideWithValue(openTestDatabase()),
  clockProvider.overrideWithValue(() => _now),
  yourWeekProvider.overrideWith(
    (ref) async => YourWeek(
      start: CalendarDate(2026, 11, 30),
      spentMinor: kes(18400),
      usualMinor: kes(20900),
    ),
  ),
  dearestWeekdayProvider.overrideWith(
    (ref) async => const DearestWeekday(
      dearest: DateTime.friday,
      cheapest: DateTime.tuesday,
      times: 2,
    ),
  ),
  leadGoalProvider.overrideWith((ref) async => withGoal ? _goal : null),
  upcomingBillsProvider.overrideWith((ref) async => const []),
  onRepeatProvider.overrideWith(
    (ref) async => (
      YearMonth(2026, 11),
      [
        RepeatPayee(
          name: 'Streamflix',
          count: 1,
          totalMinor: kes(1100),
          previousCount: 1,
          monthlySince: YearMonth(2026, 3),
        ),
        RepeatPayee(
          name: 'Ride Co',
          count: 14,
          totalMinor: kes(4820),
          previousCount: 6,
        ),
      ],
    ),
  ),
];

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  List<Override>? overrides,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: overrides ?? _overrides(),
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ListView(padding: const EdgeInsets.all(20), children: [child]),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

LedgerEntry _paid(String name, int day, {String? note}) => LedgerEntry(
  id: day,
  accountId: 1,
  occurredAt: eat(2026, 11, day),
  amountMinor: kes(500),
  direction: TransactionDirection.outflow,
  kind: TransactionKind.till,
  payeeName: name,
  note: note,
);

void main() {
  testWidgets('Your week shows last week against usual, ring full', (
    tester,
  ) async {
    await _pump(tester, const YourWeekCard());
    expect(find.text('Your week'), findsOneWidget);
    expect(find.text('Spent 18,400 · 12% under usual'), findsOneWidget);
    expect(find.byKey(const Key('home-your-week-ring-new')), findsOneWidget);
  });

  testWidgets('For you shows the dearest day and the goal', (tester) async {
    await _pump(tester, const ForYouShelf());
    expect(find.text('Fridays'), findsOneWidget);
    expect(find.text('Cost 2× a Tuesday'), findsOneWidget);
    expect(find.text('62% there'), findsOneWidget);
    expect(find.byKey(const Key('for-you-bills')), findsNothing);
  });

  testWidgets('On repeat lists regular payees and creeping habits', (
    tester,
  ) async {
    await _pump(tester, const OnRepeatSection());
    expect(find.text('On repeat · November'), findsOneWidget);
    expect(find.text('Every month since March'), findsOneWidget);
    expect(find.text('Still using?'), findsOneWidget);
    expect(find.text('14 payments · up from 6'), findsOneWidget);
  });

  testWidgets('the goal bar shows the goal and hides without one', (
    tester,
  ) async {
    await _pump(tester, const GoalMiniBar());
    expect(find.text('Goal · Emergency fund · 62%'), findsOneWidget);
    await _pump(
      tester,
      const GoalMiniBar(),
      overrides: _overrides(withGoal: false),
    );
    expect(find.byKey(const Key('goal-mini-bar')), findsNothing);
  });

  testWidgets('search suggests payees and notes, and searches to try', (
    tester,
  ) async {
    final entries = [
      _paid('Naivas', 1),
      _paid('Naivas', 2),
      _paid('Nairobi Water', 3, note: 'nai bill'),
      _paid('Sunrise Cafe', 4),
    ];
    String? picked;
    await _pump(
      tester,
      SearchSuggestions(
        entries: entries,
        query: 'nai',
        onPick: (n) => picked = n,
      ),
    );
    expect(find.text('2 payments · 1,000'), findsOneWidget);
    expect(find.text('"nai" in notes'), findsOneWidget);
    await tester.tap(find.text('Naivas'));
    expect(picked, 'Naivas');

    await _pump(
      tester,
      SearchSuggestions(entries: entries, query: '', onPick: (_) {}),
    );
    expect(find.byKey(const Key('search-try')), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Naivas'), findsOneWidget);
  });

  testWidgets('a swipe past the snap point acts, with a buzz', (tester) async {
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    var accepted = 0;
    var split = 0;
    var tapped = 0;
    await _pump(
      tester,
      SwipeToSort(
        right: (
          label: 'Accept Food',
          icon: Icons.check,
          onAction: () => accepted++,
        ),
        left: (label: 'Split', icon: Icons.call_split, onAction: () => split++),
        child: ListTile(
          title: const Text('Green Basket'),
          onTap: () => tapped++,
        ),
      ),
    );
    await tester.drag(find.text('Green Basket'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(accepted, 1);
    expect(haptics, contains('HapticFeedbackType.lightImpact'));
    await tester.drag(find.text('Green Basket'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(split, 1);
    // A short drag does nothing; a tap still opens the row.
    await tester.drag(find.text('Green Basket'), const Offset(20, 0));
    await tester.pumpAndSettle();
    expect(accepted, 1);
    await tester.tap(find.text('Green Basket'));
    expect(tapped, 1);
  });

  testWidgets('a pill button gives way while pressed', (tester) async {
    await _pump(tester, PillButton(label: 'See all', onPressed: () {}));
    double scale() =>
        tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale;
    expect(scale(), 1);
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('See all')),
    );
    await tester.pump();
    expect(scale(), pressedScale);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(scale(), 1);
    expect(find.byType(Pressable), findsOneWidget);
  });
}
