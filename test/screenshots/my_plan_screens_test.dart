// My plan, and its pace and protect sheets, for the screenshots and the
// accessibility check. Not marketing screenshots. Made-up names, amounts
// and dates.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/currency/application/currency_controller.dart';
import 'package:pesaclarity/src/features/plan/presentation/my_plan_screen.dart';
import 'package:pesaclarity/src/features/plan/presentation/plan_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../domain/fixtures.dart';
import '../helpers/fake_app_lock.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

/// Wednesday 2 December 2026, 09:41 in Nairobi.
final _now = eat(2026, 12, 2, 9, 41);

Future<int> _category(AppDatabase db, String key) async => (await (db.select(
  db.categories,
)..where((c) => c.key.equals(key))).getSingle()).id;

/// A salary on the 25th, rent and school fees in Plan, and eight weeks
/// of food, transport and airtime.
Future<void> _seed(AppDatabase db, {bool budgets = false}) async {
  Future<void> line(String name, String key, int shillings, int day) async => db
      .into(db.recurring)
      .insert(
        RecurringCompanion.insert(
          name: name,
          categoryId: Value(await _category(db, key)),
          amountMinor: kes(shillings),
          frequency: RecurrenceFrequency.monthly,
          startDate: eat(2026, 11, day, 9),
        ),
      );
  await line('Salary', 'salary', 110000, 25);
  await line('Rent', 'rent', 25000, 5);
  await line('School fees', 'school_fees', 6500, 10);
  if (budgets) {
    // Food well under its plan; transport already over.
    await line('Food', 'groceries', 40000, 1);
    await line('Transport', 'transport', 500, 1);
  }

  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
          openingBalanceMinor: Value(kes(20000)),
        ),
      );
  final food = await _category(db, 'groceries');
  final transport = await _category(db, 'transport');
  final airtime = await _category(db, 'airtime_data');
  final today = CalendarDate.local(_now);
  for (final month in [9, 10, 11]) {
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: eat(2026, month, 25, 9),
            amountMinor: kes(110000),
            direction: TransactionDirection.inflow,
            kind: const Value(TransactionKind.received),
            counterpartyName: const Value('EXAMPLE EMPLOYER LTD'),
            categoryOverrideId: Value(await _category(db, 'salary')),
            source: TransactionSource.sms,
          ),
        );
  }
  await db.batch((b) {
    void spend(CalendarDate day, int category, int shillings) => b.insert(
      db.transactions,
      TransactionsCompanion.insert(
        accountId: account,
        occurredAt: day.startInstant.add(const Duration(hours: 13)),
        amountMinor: kes(shillings),
        direction: TransactionDirection.outflow,
        kind: const Value(TransactionKind.till),
        categoryOverrideId: Value(category),
        source: TransactionSource.sms,
      ),
    );
    for (
      var day = today.addDays(-60);
      day.isBefore(today);
      day = day.addDays(1)
    ) {
      spend(day, food, day.isWeekend ? 1900 : 1300);
      spend(day, transport, day.isWeekend ? 400 : 700);
      if (day.day % 5 == 0) spend(day, airtime, 500);
    }
  });
}

Widget _app(AppDatabase db, Widget home) => ProviderScope(
  overrides: [
    appDatabaseProvider.overrideWithValue(db),
    personalDatabaseProvider.overrideWithValue(db),
    clockProvider.overrideWithValue(() => _now),
    deviceRegionProvider.overrideWithValue('KE'),
    activeSpaceProvider.overrideWithValue(Space.personal),
    ...appLockOverrides(),
  ],
  child: shotApp(home),
);

Future<void> _settle(WidgetTester tester) async {
  await settleFrames(tester);
  await tester.pumpAndSettle();
}

void main() {
  screenshot('my-plan', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    // Pushed over Plan, as the app opens it, so the back arrow shows.
    await tester.pumpWidget(
      _app(
        db,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const MyPlanScreen()),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('Open'));
    await _settle(tester);
    await snap(tester);

    await tester.tap(find.byKey(const Key('my-plan-pace')));
    await _settle(tester);
    await snap(tester, variant: 'my-plan-pace');
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);

    await tester.tap(find.byKey(const Key('my-plan-protect')));
    await _settle(tester);
    for (final name in ['Groceries and household', 'Transport']) {
      final chip = find.widgetWithText(FilterChip, name);
      if (chip.evaluate().isNotEmpty) await tester.tap(chip.first);
    }
    await _settle(tester);
    await snap(tester, variant: 'my-plan-protect');
  });

  screenshot('plan', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db, budgets: true));
    await tester.pumpWidget(_app(db, const PlanScreen()));
    await _settle(tester);
    await snap(tester);
    await snapFull(tester, variant: 'plan-full');
  });
}
