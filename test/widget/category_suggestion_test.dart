import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/features/activity/presentation/activity_screen.dart';
import 'package:pesaclarity/src/features/categoriser/application/categoriser_providers.dart';
import 'package:pesaclarity/src/features/categoriser/data/model_store.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Wednesday 28 October 2026, 08:00 EAT.
DateTime _now() => DateTime.utc(2026, 10, 28, 5);

Future<void> _seed(AppDatabase db) async {
  final mpesa = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
        ),
      );
  Future<void> till(String name, String till, int hour, int amount) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: DateTime.utc(2026, 10, 28, hour - 3),
          amountMinor: amount,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.till),
          source: TransactionSource.sms,
          counterpartyName: Value(name),
          counterpartyKind: const Value(PayeeIdentifierKind.till),
          counterpartyValue: Value(till),
        ),
      );
  await till('Naivas Juja City', '000123', 7, 144000);
  await till('John Duka', '000456', 6, 30000);
  await till('John Duka', '000456', 5, 20000);
}

Future<void> _pump(WidgetTester tester, AppDatabase db) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(_now),
        loadedCategoriserProvider.overrideWithValue(
          const AsyncData(
            LoadedCategoriser(RuleCategoriser(), ModelStatus.notInstalled),
          ),
        ),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const ActivityScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 2; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

void main() {
  testAppWidgets('one tap accepts a suggested category', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db);

    expect(find.text('Groceries and household? 90%'), findsOneWidget);
    await tester.tap(find.byTooltip('Accept Groceries and household'));
    await _settle(tester);

    expect(findDetailLine('Groceries and household · M-Pesa'), findsOneWidget);
    final log = await tester.runAsync(
      () => db.select(db.categoryConfirmations).get(),
    );
    expect(log!.single.accepted, isTrue);
  });

  testAppWidgets(
    'a chosen category is for that transaction until Use for all',
    (tester) async {
      final db = openTestDatabase();
      await tester.runAsync(() => _seed(db));
      await _pump(tester, db);

      expect(find.text('Uncategorised · Tap to choose'), findsNWidgets(2));
      await tester.tap(find.text('Uncategorised · Tap to choose').first);
      await tester.pumpAndSettle();
      expect(find.text('Choose a category'), findsOneWidget);
      await tester.tap(find.text('Eating out'));
      await _settle(tester);

      expect(findDetailLine('Eating out · M-Pesa'), findsOneWidget);
      // The other one from the same payee is left alone; the note offers it.
      expect(find.text('Uncategorised · Tap to choose'), findsOneWidget);
      expect(find.textContaining('Use Eating out for all'), findsOneWidget);
      await tester.tap(find.text('Use for all'));
      await _settle(tester);
      // Now the payee's other one takes it too.
      expect(find.text('Uncategorised · Tap to choose'), findsNothing);
    },
  );
  testAppWidgets('a payee like one sorted by hand says which one', (
    tester,
  ) async {
    final db = openTestDatabase();
    late int westlands;
    await tester.runAsync(() async {
      final mpesa = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 9),
            ),
          );
      final groceries = await (db.select(
        db.categories,
      )..where((c) => c.key.equals('groceries'))).getSingle();
      Future<int> till(
        String name,
        String till,
        int hour, {
        int? setByHand,
        int? likeSorted,
      }) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: mpesa,
              occurredAt: DateTime.utc(2026, 10, 28, hour - 3),
              amountMinor: 50000,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.till),
              source: TransactionSource.sms,
              counterpartyName: Value(name),
              counterpartyKind: const Value(PayeeIdentifierKind.till),
              counterpartyValue: Value(till),
              categoryOverrideId: Value(setByHand),
              autoCategoryId: Value(likeSorted),
              autoCategorySource: Value(
                likeSorted == null ? null : SuggestionSource.similarPayee,
              ),
              autoCategoryConfidence: Value(likeSorted == null ? null : 0.9),
            ),
          );
      // Sorted by hand; one that was already there; one sorted like it.
      await till(
        'ZAWADI GREENS KILIMANI',
        '000111',
        7,
        setByHand: groceries.id,
      );
      westlands = await till('ZAWADI GREENS WESTLANDS', '000222', 6);
      await till('ZAWADI GREENS RUAKA', '000333', 5, likeSorted: groceries.id);
    });
    await _pump(tester, db);

    // Offered, not applied: the payment was there before.
    expect(find.text('Groceries and household? 90%'), findsOneWidget);
    await tester.tap(find.text('ZAWADI GREENS WESTLANDS'));
    await tester.pumpAndSettle();
    expect(find.text('SUGGESTED CATEGORY'), findsOneWidget);
    expect(find.text('90% sure · Like ZAWADI GREENS KILIMANI'), findsOneWidget);
    await tester.tap(find.byKey(const Key('category-accept')));
    await _settle(tester);
    final log = await tester.runAsync(
      () => db.select(db.categoryConfirmations).get(),
    );
    expect(log!.single.transactionId, westlands);
    expect(log.single.accepted, isTrue);
    expect(log.single.suggestionSource, SuggestionSource.similarPayee);

    // One sorted automatically says so where its category shows.
    expect(
      findDetailLine('Groceries and household (Auto) · M-Pesa'),
      findsOneWidget,
    );
    await tester.tap(find.text('ZAWADI GREENS RUAKA'));
    await tester.pumpAndSettle();
    expect(
      find.text('Groceries and household · Like ZAWADI GREENS KILIMANI'),
      findsOneWidget,
    );
  });

  testAppWidgets('a person of the same name on another number is asked', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() async {
      final mpesa = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026, 9),
            ),
          );
      final rent = await (db.select(
        db.categories,
      )..where((c) => c.key.equals('rent'))).getSingle();
      Future<int> sent(
        String phone,
        int hour, {
        int? setByHand,
        int? likeSorted,
        int? payeeId,
      }) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: mpesa,
              occurredAt: DateTime.utc(2026, 10, 28, hour - 3),
              amountMinor: 50000,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.sent),
              source: TransactionSource.sms,
              counterpartyName: const Value('JOHN KAMAU'),
              counterpartyKind: const Value(PayeeIdentifierKind.phone),
              counterpartyValue: Value(phone),
              payeeId: Value(payeeId),
              categoryOverrideId: Value(setByHand),
              autoCategoryId: Value(likeSorted),
              autoCategorySource: Value(
                likeSorted == null ? null : SuggestionSource.similarPayee,
              ),
              autoCategoryConfidence: Value(likeSorted == null ? null : 1.0),
            ),
          );
      // Sorted by hand; another number of that name, named by the person
      // (an unnamed one is asked for a name first); and one sorted like it
      // before the app asked.
      await sent('0700***001', 7, setByHand: rent.id);
      final named = await db
          .into(db.payees)
          .insert(PayeesCompanion.insert(displayName: 'John Kamau'));
      await db
          .into(db.payeeIdentifiers)
          .insert(
            PayeeIdentifiersCompanion.insert(
              payeeId: named,
              kind: PayeeIdentifierKind.phone,
              value: '0700***002',
            ),
          );
      await sent('0700***002', 6, payeeId: named);
      await sent('0700***003', 5, likeSorted: rent.id);
    });
    await _pump(tester, db);

    const reason =
        'Same name as JOHN KAMAU on 0700 ••• 001, but this is another '
        'number: it may be someone else';
    expect(find.text('Rent and housing? 60%'), findsOneWidget);
    await tester.tap(find.text('Rent and housing? 60%'));
    await tester.pumpAndSettle();
    expect(find.text('60% sure · $reason'), findsOneWidget);
    // No whole number is shown.
    expect(find.textContaining('0700***'), findsNothing);
    Navigator.of(tester.element(find.text('60% sure · $reason'))).pop();
    await tester.pumpAndSettle();

    expect(findDetailLine('Rent and housing (Auto) · M-Pesa'), findsOneWidget);
    await tester.tap(findDetailLine('Rent and housing (Auto) · M-Pesa'));
    await tester.pumpAndSettle();
    expect(find.text('Rent and housing · $reason'), findsOneWidget);
  });
}
