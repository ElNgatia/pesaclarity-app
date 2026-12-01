import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/features/review/presentation/not_yet_sorted_screen.dart';
import 'package:pesaclarity/src/features/review/presentation/sorting_screens.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/test_app.dart';

/// Tuesday 1 December 2026, 09:00 in Nairobi.
final _now = DateTime.utc(2026, 12, 1, 6);

Future<void> _seed(AppDatabase db) async {
  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 11),
        ),
      );
  Future<void> add(
    int id,
    DateTime at,
    int minor, {
    bool inflow = false,
    String? name,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          id: Value(id),
          accountId: account,
          occurredAt: at,
          amountMinor: minor,
          direction: inflow
              ? TransactionDirection.inflow
              : TransactionDirection.outflow,
          kind: Value(inflow ? TransactionKind.received : TransactionKind.till),
          counterpartyName: Value(name),
          source: TransactionSource.sms,
        ),
      );
  // Three from Example Grocers on different days, one from someone not
  // named, and the same payment to Example Saver twice.
  await add(1, DateTime.utc(2026, 11, 28, 9), 124000, name: 'Example Grocers');
  await add(2, DateTime.utc(2026, 11, 29, 9), 65000, name: 'Example Grocers');
  await add(3, DateTime.utc(2026, 11, 30, 9), 42000, name: 'Example Grocers');
  await add(
    4,
    DateTime.utc(2026, 11, 30, 10),
    50000,
    inflow: true,
    name: 'Example Friend',
  );
  await add(5, DateTime.utc(2026, 11, 27, 9), 200000, name: 'Example Saver');
  await add(6, DateTime.utc(2026, 11, 27, 9, 5), 200000, name: 'Example Saver');
}

Future<void> _pump(WidgetTester tester, AppDatabase db, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => _now),
      ],
      child: MaterialApp(theme: AppTheme.light, home: home),
    ),
  );
  await settleFrames(tester);
}

void main() {
  late AppDatabase db;
  setUp(() => db = openTestDatabase());

  testAppWidgets('a skipped row leaves the list and the count, with Undo, '
      'then offers the rest like it', (tester) async {
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const NotYetSortedScreen());
    expect(find.text('All 4'), findsOneWidget);
    expect(find.byKey(const Key('skip-unsorted-1')), findsOneWidget);

    await tester.tap(find.byKey(const Key('skip-unsorted-3')));
    await settleFrames(tester);
    expect(find.byKey(const Key('unsorted-3')), findsNothing);
    expect(find.text('Skipped Example Grocers.'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Skip all 2 from Example Grocers?'), findsOneWidget);

    await tester.tap(find.text('Skip 2'));
    await settleFrames(tester);
    expect(find.text('All 1'), findsOneWidget);
    final skipped = await tester.runAsync(
      () => db.select(db.skippedItems).get(),
    );
    expect(skipped!.map((s) => s.key).toSet(), {
      'transaction:1',
      'transaction:2',
      'transaction:3',
    });
    // In totals still: the rows themselves are untouched, and nothing was
    // learned from them.
    expect(
      await tester.runAsync(() => db.select(db.transactions).get()),
      hasLength(6),
    );
    expect(
      await tester.runAsync(() => db.select(db.categoryCorrections).get()),
      isEmpty,
    );
  });

  testAppWidgets('a swipe skips too', (tester) async {
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const NotYetSortedScreen());
    await tester.drag(
      find.byKey(const ValueKey('unsorted-4')),
      const Offset(-600, 0),
    );
    await settleFrames(tester);
    expect(find.byKey(const ValueKey('unsorted-4')), findsNothing);
    expect(find.text('Skipped Example Friend.'), findsOneWidget);
  });

  testAppWidgets('a likely duplicate is never skipped: keep both or remove '
      'one', (tester) async {
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const NotYetSortedScreen());
    expect(find.text('Looks like a duplicate'), findsOneWidget);
    expect(find.byKey(const Key('skip-unsorted-5')), findsNothing);
    expect(find.byKey(const Key('skip-unsorted-6')), findsNothing);

    await tester.tap(find.byKey(const Key('keep-both-5')));
    await settleFrames(tester);
    expect(find.text('Looks like a duplicate'), findsNothing);
    expect(find.byKey(const Key('skip-unsorted-5')), findsOneWidget);
  });

  testAppWidgets('Skipped lists them; tapping one brings it back', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await _seed(db);
      await db
          .into(db.skippedItems)
          .insert(
            SkippedItemsCompanion.insert(
              key: 'thing:read-again',
              skippedAt: _now,
              title: 'Read your messages again',
            ),
          );
    });
    await _pump(tester, db, const SkippedScreen());
    expect(find.text('Skipped (1)'), findsOneWidget);
    expect(find.text('Skipped today'), findsOneWidget);
    await tester.tap(find.text('Read your messages again'));
    await settleFrames(tester);
    expect(
      await tester.runAsync(() => db.select(db.skippedItems).get()),
      isEmpty,
    );
  });
}
