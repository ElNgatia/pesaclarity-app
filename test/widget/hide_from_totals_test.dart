// Hide from totals and Count in totals again, from a message's row in
// Activity (decision 0036). Synthetic names and numbers only.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/activity/presentation/activity_screen.dart';
import 'package:pesaclarity/src/features/categoriser/application/categoriser_providers.dart';
import 'package:pesaclarity/src/features/categoriser/data/model_store.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Thursday 19 November 2026, 09:30 in Nairobi.
DateTime _now() => DateTime.utc(2026, 11, 19, 6, 30);

/// A team dinner the office paid back, read from M-Pesa yesterday, and
/// groceries the same evening.
Future<int> _seed(AppDatabase db) async {
  final mpesa = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
        ),
      );
  final transactions = DriftTransactionsRepository(db);
  // Sorted already, so a tap opens the transaction's own sheet.
  final eatingOut = (await (db.select(
    db.categories,
  )..where((c) => c.key.equals('eating_out'))).getSingle()).id;
  TransactionsCompanion read(String name, int minor, int hour, String code) =>
      TransactionsCompanion.insert(
        accountId: mpesa,
        occurredAt: DateTime.utc(2026, 11, 18, hour),
        amountMinor: minor,
        direction: TransactionDirection.outflow,
        kind: const Value(TransactionKind.till),
        source: TransactionSource.sms,
        counterpartyName: Value(name),
        receiptNo: Value(code),
        messageHash: Value('made-up-$code'),
        categoryOverrideId: Value(eatingOut),
      );
  await transactions.add(read('GREEN BASKET', 280200, 15, 'TKR0000002'));
  return transactions.add(read('KAHAWA CORNER CAFE', 320000, 17, 'TKR0000001'));
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

void main() {
  testAppWidgets('a message hidden from totals stays in Activity, in grey, '
      'leaves the week, and can be counted again', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(_now),
          activeSpaceProvider.overrideWithValue(Space.personal),
          loadedCategoriserProvider.overrideWithValue(
            const AsyncData(
              LoadedCategoriser(RuleCategoriser(), ModelStatus.notInstalled),
            ),
          ),
        ],
        child: MaterialApp(theme: AppTheme.light, home: const ActivityScreen()),
      ),
    );
    await _settle(tester);
    expect(find.text('6,002'), findsOneWidget);

    await tester.tap(find.text('KAHAWA CORNER CAFE'));
    await _settle(tester);
    expect(
      find.text(
        "From M-Pesa's message, so its amount and date stay as the message "
        'says.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('transaction-hide')));
    await _settle(tester);

    expect(find.text('KAHAWA CORNER CAFE is hidden from totals.'), findsOne);
    expect(find.textContaining('Hidden from totals'), findsWidgets);
    // Out this week: the groceries only.
    expect(find.text('2,802'), findsWidgets);
    expect(find.text('6,002'), findsNothing);
    final hidden = await tester.runAsync(
      () =>
          (db.select(db.transactions)
                ..where((t) => t.counterpartyName.equals('KAHAWA CORNER CAFE')))
              .getSingle(),
    );
    expect(hidden!.hiddenFromTotals, isTrue);

    // Undo counts it again.
    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(find.text('6,002'), findsOneWidget);

    // Hidden again, then found under the type menu's Hidden from totals.
    await tester.tap(find.text('KAHAWA CORNER CAFE'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('transaction-hide')));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('activity-types')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('activity-type-hidden')));
    await _settle(tester);
    expect(find.text('GREEN BASKET'), findsNothing);
    expect(find.text('KAHAWA CORNER CAFE'), findsOneWidget);

    await tester.tap(find.text('KAHAWA CORNER CAFE'));
    await _settle(tester);
    expect(
      find.text(
        "Hidden from totals. It still counts in M-Pesa's balance, as the "
        'message says.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('transaction-unhide')));
    await _settle(tester);
    expect(
      find.text('KAHAWA CORNER CAFE counts in totals again.'),
      findsOneWidget,
    );
    expect(find.text('KAHAWA CORNER CAFE'), findsNothing);
  });
}
