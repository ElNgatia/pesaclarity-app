// "Your week", "For you", "On repeat", the goal bar, search suggestions and
// a row mid-swipe, for the accessibility check (tool/accessibility.sh):
// each at every text size, in light and dark. Not marketing screenshots,
// so tool/screenshots.sh skips them. Every name and amount is made up.
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
import 'package:pesaclarity/src/shared/widgets/swipe_to_sort.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

/// Monday 7 December 2026, 9:41.
final _now = eat(2026, 12, 7, 9, 41);

LedgerEntry _paid(String name, int day, {String? note}) => LedgerEntry(
  id: day,
  accountId: 1,
  occurredAt: eat(2026, 11, day),
  amountMinor: kes(1450),
  direction: TransactionDirection.outflow,
  kind: TransactionKind.till,
  payeeName: name,
  note: note,
);

final _entries = [
  for (var d = 1; d < 9; d++) _paid('Green Basket', d),
  _paid('Greenfield Water', 10, note: 'green bill'),
  _paid('Sunrise Cafe', 11),
];

void _shot(String name, Widget body) {
  if (!checkAccessibility) return;
  screenshot(name, (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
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
          leadGoalProvider.overrideWith(
            (ref) async => SavingsGoal(
              id: 1,
              name: 'Emergency fund',
              targetMinor: kes(50000),
              savedMinor: kes(31000),
            ),
          ),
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
        ],
        child: shotApp(
          Scaffold(
            body: ListView(padding: const EdgeInsets.all(20), children: [body]),
          ),
        ),
      ),
    );
    await settleFrames(tester);
    await tester.pumpAndSettle();
    await snap(tester);
  });
}

void main() {
  _shot(
    'home-your-week-for-you',
    const Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [YourWeekCard(), ForYouShelf(), GoalMiniBar()],
    ),
  );
  _shot('insights-on-repeat', const OnRepeatSection());
  _shot(
    'activity-search-suggestions',
    Column(
      children: [
        SearchSuggestions(entries: _entries, query: 'gre', onPick: (_) {}),
        SearchSuggestions(entries: _entries, query: '', onPick: (_) {}),
      ],
    ),
  );
  _shot(
    'activity-swipe-to-sort',
    SwipeToSort(
      right: (label: 'Accept Food', icon: Icons.check, onAction: () {}),
      left: (label: 'Split', icon: Icons.call_split, onAction: () {}),
      child: const ListTile(
        title: Text('Green Basket'),
        subtitle: Text('Food? 84%'),
      ),
    ),
  );
}
