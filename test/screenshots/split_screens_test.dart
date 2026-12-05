// Split one payment: the split screen, "Remember this split?", Activity's
// split row opened, and Plan's bill with parts, for the screenshots and
// the accessibility check. Made-up names, amounts and dates.
import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/split_repository.dart';
import 'package:pesaclarity/src/domain/plan/plan_inputs.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/split/split_payment.dart';
import 'package:pesaclarity/src/features/activity/presentation/activity_screen.dart';
import 'package:pesaclarity/src/features/currency/application/currency_controller.dart';
import 'package:pesaclarity/src/features/plan/presentation/plan_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/features/split/presentation/remember_split_sheet.dart';
import 'package:pesaclarity/src/features/split/presentation/split_screen.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';

import '../domain/fixtures.dart';
import '../helpers/fake_app_lock.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

/// Wednesday 2 December 2026, 09:41 in Nairobi.
final _now = eat(2026, 12, 2, 9, 41);

Future<int> _category(AppDatabase db, String key) async => (await (db.select(
  db.categories,
)..where((c) => c.key.equals(key))).getSingle()).id;

/// Rent and water paid together on the 1st, and KPLC tokens. Returns the
/// rent payment's id.
Future<int> _seed(AppDatabase db, {bool split = true}) async {
  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
          openingBalanceMinor: Value(kes(60000)),
        ),
      );
  final housing = await _category(db, 'rent');
  final utilities = await _category(db, 'utilities');
  final payee = await db
      .into(db.payees)
      .insert(
        PayeesCompanion.insert(
          displayName: 'Greenview Apartments',
          defaultCategoryId: Value(housing),
        ),
      );
  final rent = await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: account,
          occurredAt: eat(2026, 12, 1, 8),
          amountMinor: kes(26400),
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.paybill),
          payeeId: Value(payee),
          source: TransactionSource.sms,
        ),
      );
  await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: account,
          occurredAt: eat(2026, 12, 1, 18),
          amountMinor: kes(1500),
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.paybill),
          counterpartyName: const Value('KPLC tokens'),
          categoryOverrideId: Value(utilities),
          source: TransactionSource.sms,
        ),
      );
  final splits = SplitRepository(db);
  if (split) {
    await splits.saveSplit(rent, [
      TransactionPart(
        amountMinor: kes(25000),
        categoryId: housing,
        note: 'Rent',
      ),
      TransactionPart(
        amountMinor: kes(1400),
        categoryId: utilities,
        note: 'Water',
      ),
    ]);
  }
  final house = await db
      .into(db.recurring)
      .insert(
        RecurringCompanion.insert(
          name: 'House',
          amountMinor: kes(26400),
          frequency: RecurrenceFrequency.monthly,
          startDate: eat(2026, 11, 1, 9),
        ),
      );
  await splits.saveBillParts(house, [
    BillPart(name: 'Rent', categoryId: housing, amountMinor: kes(25000)),
    BillPart(
      name: 'Water',
      categoryId: utilities,
      amountMinor: kes(1400),
      isAbout: true,
    ),
  ]);
  return rent;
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
  screenshot('split', (tester) async {
    final db = openTestDatabase();
    final id = await tester.runAsync(() => _seed(db, split: false));
    await tester.pumpWidget(_app(db, SplitScreen(transactionId: id!)));
    await _settle(tester);
    await snap(tester);
  });

  screenshot('split-remember', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await tester.pumpWidget(
      _app(
        db,
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showRememberSplit(
                  context,
                  payeeName: 'Greenview',
                  totalMinor: kes(26400),
                  parts: [
                    TransactionPart(amountMinor: kes(25000), categoryId: 1),
                    TransactionPart(amountMinor: kes(1400), categoryId: 2),
                  ],
                  names: const ['Rent', 'Water'],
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
  });

  screenshot('activity-split', (tester) async {
    final db = openTestDatabase();
    final id = await tester.runAsync(() => _seed(db));
    await tester.pumpWidget(
      _app(db, tabShell(const ActivityScreen(), tabs: personalTabs, index: 1)),
    );
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(Key('activity-split-$id')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _settle(tester);
    await tester.tap(find.text('Greenview Apartments').first);
    await _settle(tester);
    expect(find.byKey(Key('split-parts-$id')), findsOneWidget);
    await snap(tester);
  });

  screenshot('plan-bill-parts', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await tester.pumpWidget(
      _app(db, tabShell(const PlanScreen(), tabs: personalTabs, index: 2)),
    );
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.textContaining('House · 2 parts'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _settle(tester);
    await snap(tester);
  });
}
