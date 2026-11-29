// Recently deleted transactions: what was deleted by hand in the open
// space, kept 30 days, put back as it was (decision 0036). Synthetic names
// and numbers only.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/transaction_edits.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/activity/presentation/recently_deleted_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Thursday 19 November 2026, 09:30 in Nairobi.
DateTime _now() => DateTime.utc(2026, 11, 19, 6, 30);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

void main() {
  testAppWidgets('lists what was deleted, with when it goes, and Restore '
      'puts it back with its id', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openTestDatabase();
    final id = (await tester.runAsync(() async {
      final cash = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'Cash',
              type: AccountType.cash,
              openingDate: DateTime.utc(2026, 9),
            ),
          );
      final transactions = DriftTransactionsRepository(db);
      final id = await transactions.add(
        TransactionsCompanion.insert(
          accountId: cash,
          occurredAt: DateTime.utc(2026, 11, 18, 5, 15),
          amountMinor: 50000,
          direction: TransactionDirection.outflow,
          source: TransactionSource.manual,
          counterpartyName: const Value('Mama Mboga'),
        ),
      );
      await TransactionEdits(db, transactions, clock: _now).delete(id);
      return id;
    }))!;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(_now),
          activeSpaceProvider.overrideWithValue(Space.personal),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const RecentlyDeletedTransactionsScreen(),
        ),
      ),
    );
    await _settle(tester);

    expect(find.text('Recently deleted transactions'), findsOneWidget);
    expect(find.text('Mama Mboga'), findsOneWidget);
    expect(
      find.text('-500 · Cash · Yesterday · goes on Sat 19 Dec'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(Key('deleted-restore-$id')));
    await _settle(tester);
    expect(find.text('Put back Mama Mboga.'), findsOneWidget);
    // A note from the theme, as every note is.
    expect(
      tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor,
      isNull,
    );
    expect(find.byKey(Key('deleted-$id')), findsNothing);
    final back = await tester.runAsync(
      () => (db.select(
        db.transactions,
      )..where((t) => t.id.equals(id))).getSingleOrNull(),
    );
    expect(back!.counterpartyName, 'Mama Mboga');
  });
}
