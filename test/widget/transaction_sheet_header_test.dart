import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/features/payees/presentation/transaction_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Thursday 19 November 2026, 09:30 in Nairobi.
final _now = DateTime.utc(2026, 11, 19, 6, 30);

void main() {
  Future<void> pumpSheet(
    WidgetTester tester,
    AppDatabase db,
    int transactionId,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => _now),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: TransactionSheet(transactionId: transactionId)),
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
  }

  Future<int> add(
    AppDatabase db, {
    required String account,
    required AccountType type,
    required DateTime at,
    TransactionKind? kind,
    TransactionSource source = TransactionSource.manual,
  }) async {
    final accountId = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: account,
            type: type,
            openingDate: DateTime.utc(2026, 9),
          ),
        );
    return db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: accountId,
            occurredAt: at,
            amountMinor: 50000,
            direction: TransactionDirection.outflow,
            kind: Value(kind),
            source: source,
            counterpartyName: const Value('Mama Mboga'),
          ),
        );
  }

  testAppWidgets('cash typed in: the day as the app says it, and that it '
      'was added by hand (decision 0036)', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(
      // Saturday 14 November, 17:00 in Nairobi.
      () => add(
        db,
        account: 'Cash in hand',
        type: AccountType.cash,
        at: DateTime.utc(2026, 11, 14, 14),
      ),
    ))!;
    await pumpSheet(tester, db, id);

    expect(
      find.text('Sat 14 Nov 17:00 · Cash in hand · Added by hand'),
      findsOneWidget,
    );
    expect(find.textContaining('2026-11-14'), findsNothing);
    expect(find.textContaining('· Bank'), findsNothing);
  });

  testAppWidgets('one from another year says its year', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(
      // Friday 14 November 2025, 17:00 in Nairobi.
      () => add(
        db,
        account: 'Cash in hand',
        type: AccountType.cash,
        at: DateTime.utc(2025, 11, 14, 14),
      ),
    ))!;
    await pumpSheet(tester, db, id);

    expect(
      find.text('Fri 14 Nov 2025 17:00 · Cash in hand · Added by hand'),
      findsOneWidget,
    );
  });

  testAppWidgets("one the app wrote with no kind reads as its account's", (
    tester,
  ) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(
      // A SACCO's entry, kept by the app.
      () => add(
        db,
        account: 'Mwangaza SACCO',
        type: AccountType.sacco,
        at: DateTime.utc(2026, 11, 14, 14),
      ),
    ))!;
    await pumpSheet(tester, db, id);

    expect(
      find.text('Sat 14 Nov 17:00 · Mwangaza SACCO · SACCO'),
      findsOneWidget,
    );
  });

  testAppWidgets('a message from yesterday keeps its own kind', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(
      () => add(
        db,
        account: 'M-Pesa',
        type: AccountType.mpesa,
        at: DateTime.utc(2026, 11, 18, 16),
        kind: TransactionKind.till,
        source: TransactionSource.sms,
      ),
    ))!;
    await pumpSheet(tester, db, id);

    expect(find.text('Yesterday 19:00 · M-Pesa · Buy Goods'), findsOneWidget);
  });
}
