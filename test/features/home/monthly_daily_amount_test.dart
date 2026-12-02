import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/income/income_sources.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/habits/presentation/within_daily_amount_widgets.dart';
import 'package:pesaclarity/src/features/home/application/home_safe_provider.dart';
import 'package:pesaclarity/src/features/home/application/safe_to_spend_provider.dart';
import 'package:pesaclarity/src/features/income/application/income_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/test_app.dart';

/// A salary alone, KES 30,000 for food this month and KES 24,000 of it
/// spent on 10 October.
Future<void> _seed(AppDatabase db) async {
  final food = await db
      .into(db.categories)
      .insert(
        CategoriesCompanion.insert(
          name: 'Example food',
          type: CategoryType.expense,
          isDailySpending: const Value(true),
        ),
      );
  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026),
        ),
      );
  await db
      .into(db.recurring)
      .insert(
        RecurringCompanion.insert(
          name: 'Food',
          categoryId: Value(food),
          amountMinor: 3000000,
          frequency: RecurrenceFrequency.monthly,
          startDate: DateTime.utc(2026),
        ),
      );
  await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: account,
          occurredAt: DateTime.utc(2026, 10, 10, 9),
          amountMinor: 2400000,
          direction: TransactionDirection.outflow,
          categoryOverrideId: Value(food),
          source: TransactionSource.manual,
        ),
      );
}

Future<ProviderContainer> _at(AppDatabase db, DateTime now) async {
  final c = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => now),
    ],
  );
  addTearDown(c.dispose);
  // A salary alone, chosen before Home reads, so it never plans to the
  // next money.
  await c.read(incomeSourcesProvider.notifier).choose({IncomeSource.salary});
  // Listened, as Home does.
  c
    ..listen(safeToSpendTodayProvider, (_, _) {})
    ..listen(incomeSourcesProvider, (_, _) {})
    ..listen(homeSafeProvider, (_, _) {});
  return c;
}

Future<int?> _daily(Future<ProviderContainer> at) async {
  final c = await at;
  final safe = await c.read(safeToSpendTodayProvider.future);
  expect(safe, isNotNull);
  expect(c.read(homeSafeProvider).monthly, isNotNull);
  return c.read(monthlyDailyAmountProvider.future);
}

void main() {
  test('a salary alone keeps a daily amount each day: the month left over '
      'the days left, today included', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await _seed(db);

    // Monday 26 October, 08:00 EAT: KES 6,000 left over 6 days.
    final monday = await _daily(_at(db, DateTime.utc(2026, 10, 26, 5)));
    expect(monday, (3000000 - 2400000) ~/ 6);
    // Tuesday: over the 5 days left.
    final tuesday = await _daily(_at(db, DateTime.utc(2026, 10, 27, 5)));
    expect(tuesday, (3000000 - 2400000) ~/ 5);

    final rows = await db.select(db.dailyAmounts).get();
    expect(
      {for (final r in rows) CalendarDate.local(r.day): r.dailyMinor},
      {CalendarDate(2026, 10, 26): monday, CalendarDate(2026, 10, 27): tuesday},
    );
  });

  testAppWidgets('the days within card shows for a salary alone', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() async {
      await _seed(db);
      await _daily(_at(db, DateTime.utc(2026, 10, 26, 5)));
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 10, 27, 5)),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: WithinDailyAmountCard()),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await settleFrames(tester);
    }
    // Monday spent nothing, within its KES 1,000.
    expect(find.byKey(const Key('home-within')), findsOneWidget);
    expect(find.text('1 day within your daily amount'), findsOneWidget);
  });
}
