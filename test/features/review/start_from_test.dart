import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/review/application/sort_from_providers.dart';
import 'package:pesaclarity/src/features/review/presentation/not_yet_sorted_screen.dart';
import 'package:pesaclarity/src/features/review/presentation/sorting_screens.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../helpers/test_app.dart';

/// Tuesday 1 December 2026, 09:00 in Nairobi.
final _now = DateTime.utc(2026, 12, 1, 6);

/// 60 payments with no category, one a day back from 30 November.
Future<void> _seed(AppDatabase db) async {
  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
        ),
      );
  for (var i = 0; i < 60; i++) {
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: account,
            occurredAt: DateTime.utc(
              2026,
              11,
              30,
              9,
            ).subtract(Duration(days: i)),
            amountMinor: 10000 + i * 100,
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.till),
            counterpartyName: Value('Example Shop $i'),
            source: TransactionSource.sms,
          ),
        );
  }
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

  test('a start day asks about that day on, and brought back messages', () {
    final from = SortFrom(day: CalendarDate(2026, 11, 1));
    expect(from.asks(CalendarDate(2026, 10, 31)), isFalse);
    expect(from.asks(CalendarDate(2026, 11, 1)), isTrue);
    expect(const SortFrom().asks(CalendarDate(2000, 1, 1)), isTrue);
  });

  testAppWidgets('50 or more waiting: start from the last 30 days, the '
      'rest left as they are', (tester) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const NotYetSortedScreen());
    expect(find.text('60 waiting. Start from a recent date?'), findsOneWidget);

    await tester.tap(find.byKey(const Key('start-from-choose')));
    await settleFrames(tester);
    expect(find.text('Start sorting from…'), findsOneWidget);
    // Last 30 days is the default: from 1 Nov, 30 to sort.
    expect(find.text('From 1 Nov · 30 to sort'), findsOneWidget);
    expect(find.text('All 60'), findsWidgets);
    await tester.ensureVisible(find.byKey(const Key('start-from-go')));
    await tester.tap(find.byKey(const Key('start-from-go')));
    await settleFrames(tester);

    expect(find.text('All 30'), findsOneWidget);
    expect(find.byKey(const Key('start-from-card')), findsNothing);
    // Nothing was changed or deleted.
    expect(
      await tester.runAsync(() => db.select(db.transactions).get()),
      hasLength(60),
    );
  });

  testAppWidgets('Profile › Sorting shows the day and sorts everything '
      'again', (tester) async {
    await tester.runAsync(() async {
      await _seed(db);
      await db
          .into(db.appSettings)
          .insertOnConflictUpdate(
            AppSettingsCompanion.insert(
              key: SortFromController.settingsKey,
              value: '{"day":"2026-11-1","broughtBack":[]}',
            ),
          );
    });
    await _pump(tester, db, const SortingScreen());
    expect(find.text('1 Nov 2026'), findsOneWidget);
    await tester.tap(find.byKey(const Key('sort-everything-again')));
    await settleFrames(tester);
    expect(find.text('Everything'), findsOneWidget);
    expect(find.text('Everything is back to sort.'), findsOneWidget);
  });
}
