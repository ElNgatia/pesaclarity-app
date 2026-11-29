import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/categories_repository.dart';
import 'package:pesaclarity/src/features/insights/presentation/category_breakdown_screen.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

// Made-up money: an Uber ride, and a refund filed under Transport itself.

void main() {
  testAppWidgets('a refund in the category: the total is net of it, the '
      'shares are of what was spent and the bar stays whole', (tester) async {
    final db = openTestDatabase();
    final transport = (await tester.runAsync(() async {
      final repo = DriftCategoriesRepository(db);
      final transport = (await repo.byKey('transport'))!.id;
      final uber = await repo.create(
        name: 'Uber',
        type: CategoryType.expense,
        parentId: transport,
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
      Future<void> add(
        int day,
        int shillings,
        int category, {
        bool back = false,
      }) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: eat(2026, 11, day, 8),
              amountMinor: kes(shillings),
              direction: back
                  ? TransactionDirection.inflow
                  : TransactionDirection.outflow,
              kind: Value(
                back ? TransactionKind.received : TransactionKind.till,
              ),
              counterpartyName: const Value('EXAMPLE RIDES'),
              source: TransactionSource.manual,
              categoryOverrideId: Value(category),
            ),
          );
      await add(3, 1000, uber);
      await add(4, 400, transport, back: true);
      return transport;
    }))!;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          // Friday 20 November 2026, 18:00 EAT.
          clockProvider.overrideWithValue(() => eat(2026, 11, 20, 18)),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: CategoryBreakdownScreen(categoryId: transport),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }

    expect(
      tester.widget<Text>(find.byKey(const Key('breakdown-total'))).data,
      'KES 600',
    );
    expect(find.text('1 transaction · 100%'), findsOneWidget);
    expect(find.text('1 transaction · 0%'), findsOneWidget);
    // The bar is no wider than its card: nothing overflowed.
    expect(tester.takeException(), isNull);
  });
}
