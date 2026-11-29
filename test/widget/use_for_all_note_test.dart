import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/categories_repository.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/features/activity/presentation/activity_screen.dart';
import 'package:pesaclarity/src/features/categoriser/application/categoriser_providers.dart';
import 'package:pesaclarity/src/features/categoriser/data/model_store.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';
import 'package:pesaclarity/src/shared/widgets/app_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

// The note that offers "Use for all" after a category is chosen: it goes
// on its own and when the person moves on, never covers a sheet's buttons,
// and says what it changed, with Undo.

/// Wednesday 28 October 2026, 08:00 EAT.
DateTime _now() => DateTime.utc(2026, 10, 28, 5);

final _rules = loadedCategoriserProvider.overrideWithValue(
  const AsyncData(
    LoadedCategoriser(RuleCategoriser(), ModelStatus.notInstalled),
  ),
);

Future<int> _category(AppDatabase db, String key) async => (await (db.select(
  db.categories,
)..where((c) => c.key.equals(key))).getSingle()).id;

/// An M-Pesa account with a supermarket till and three payments to a duka:
/// two not sorted yet, one sorted automatically and one set by hand.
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
  final transport = await _category(db, 'transport');
  final groceries = await _category(db, 'groceries');
  Future<void> till(
    String name,
    String till,
    int hour, {
    int? auto,
    int? setByHand,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: DateTime.utc(2026, 10, 28, hour - 3),
          amountMinor: 20000 + hour * 100,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.till),
          source: TransactionSource.sms,
          counterpartyName: Value(name),
          counterpartyKind: const Value(PayeeIdentifierKind.till),
          counterpartyValue: Value(till),
          autoCategoryId: Value(auto),
          autoCategorySource: Value(
            auto == null ? null : SuggestionSource.rules,
          ),
          autoCategoryConfidence: Value(auto == null ? null : 0.8),
          categoryOverrideId: Value(setByHand),
        ),
      );
  await till('Naivas Juja City', '000123', 7);
  await till('John Duka', '000456', 6);
  await till('John Duka', '000456', 5);
  await till('John Duka', '000456', 4, auto: transport);
  await till('John Duka', '000456', 3, setByHand: groceries);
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
        _rules,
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

/// Chooses [category] for the first payment not sorted yet.
Future<void> _choose(WidgetTester tester, String category) async {
  await tester.tap(
    find.text('Uncategorised · Tap to choose').hitTestable().first,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(category).hitTestable());
  await _settle(tester);
}

/// Every transaction's categories, the payee choices remembered and the
/// payees' own categories: what Undo must put back.
Future<List<Object?>> _state(WidgetTester tester, AppDatabase db) async =>
    (await tester.runAsync(() async {
      final rows = await (db.select(
        db.transactions,
      )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
      return [
        for (final t in rows)
          (
            t.id,
            t.categoryOverrideId,
            t.autoCategoryId,
            t.autoCategorySource,
            t.autoCategoryConfidence,
          ),
        for (final c in await db.select(db.categoryCorrections).get())
          (c.payeeKey, c.categoryId),
        for (final p in await db.select(db.payees).get())
          (p.id, p.defaultCategoryId),
      ];
    }))!;

const _offer = 'Use Eating out for all John Duka transactions?';

void main() {
  testAppWidgets('the note goes on its own after a few seconds', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db);

    await _choose(tester, 'Eating out');
    expect(find.text(_offer), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.text(_offer), findsNothing);
  });

  testAppWidgets('opening another transaction takes the note away, clear of '
      "the sheet's buttons", (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db);

    await _choose(tester, 'Eating out');
    expect(find.text(_offer), findsOneWidget);

    await tester.tap(find.text('Naivas Juja City'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('category-accept')), findsOneWidget);
    expect(find.text(_offer), findsNothing);
    expect(find.byKey(const Key('category-accept')).hitTestable(), findsOne);
    expect(find.byKey(const Key('category-change')).hitTestable(), findsOne);
  });

  testAppWidgets('Use for all says how many changed, and Undo puts back '
      'exactly what was there', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db);

    await _choose(tester, 'Eating out');
    final before = await _state(tester, db);
    await tester.tap(find.text('Use for all'));
    await _settle(tester);

    // The other one not sorted and the one sorted automatically; not the
    // one set by hand.
    expect(
      find.text('Changed 2 other John Duka transactions to Eating out.'),
      findsOneWidget,
    );
    expect(findDetailLine('Groceries and household · M-Pesa'), findsOneWidget);
    expect(await _state(tester, db), isNot(before));

    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(find.text('Put back as it was.'), findsOneWidget);
    expect(await _state(tester, db), before);
    expect(find.text('Uncategorised · Tap to choose'), findsOneWidget);
    expect(findDetailLine('Transport (Auto) · M-Pesa'), findsOneWidget);
  });

  testAppWidgets('from a transaction, the note waits until its sheet closes, '
      'and Undo gives the payee back their category', (tester) async {
    final db = openTestDatabase();
    late int payee;
    await tester.runAsync(() async {
      await _seed(db);
      payee = await db
          .into(db.payees)
          .insert(
            PayeesCompanion.insert(
              displayName: 'John Duka',
              defaultCategoryId: Value(await _category(db, 'shopping')),
            ),
          );
      await (db.update(db.transactions)
            ..where((t) => t.counterpartyValue.equals('000456')))
          .write(TransactionsCompanion(payeeId: Value(payee)));
    });
    await _pump(tester, db);

    await tester.tap(find.text('John Duka').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Category').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eating out'));
    await _settle(tester);
    // Still in the transaction's sheet: nothing over it.
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.text(_offer), findsNothing);

    final before = await _state(tester, db);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    expect(find.text(_offer), findsOneWidget);
    await tester.tap(find.text('Use for all'));
    await _settle(tester);
    expect(
      find.text('Changed 2 other John Duka transactions to Eating out.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect(await _state(tester, db), before);
  });

  testAppWidgets('a category set by hand between Use for all and Undo is '
      'kept by Undo', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db);

    await _choose(tester, 'Eating out');
    await tester.tap(find.text('Use for all'));
    await _settle(tester);
    expect(
      find.text('Changed 2 other John Duka transactions to Eating out.'),
      findsOneWidget,
    );

    // The one sorted automatically is set by hand before Undo.
    final shopping = (await tester.runAsync(() => _category(db, 'shopping')))!;
    final auto = (await tester.runAsync(
      () =>
          (db.select(db.transactions)..where(
                (t) => t.autoCategorySource.equalsValue(
                  SuggestionSource.correction,
                ),
              ))
              .get(),
    ))!;
    final byHand = auto.first.id;
    await tester.runAsync(
      () => DriftCategoriesRepository(db).setOverride(byHand, shopping),
    );
    await _settle(tester);

    await tester.tap(find.text('Undo'));
    await _settle(tester);
    final rows = (await tester.runAsync(
      () => db.select(db.transactions).get(),
    ))!;
    expect(
      rows.singleWhere((t) => t.id == byHand).categoryOverrideId,
      shopping,
    );
    // The other one Use for all changed is put back.
    expect(
      rows.singleWhere((t) => t.id == auto.last.id).autoCategorySource,
      isNot(SuggestionSource.correction),
    );
  });

  testAppWidgets('from a transaction, a category set by hand on it before '
      'Undo is kept', (tester) async {
    final db = openTestDatabase();
    late int payee;
    await tester.runAsync(() async {
      await _seed(db);
      payee = await db
          .into(db.payees)
          .insert(
            PayeesCompanion.insert(
              displayName: 'John Duka',
              defaultCategoryId: Value(await _category(db, 'shopping')),
            ),
          );
      await (db.update(db.transactions)
            ..where((t) => t.counterpartyValue.equals('000456')))
          .write(TransactionsCompanion(payeeId: Value(payee)));
    });
    await _pump(tester, db);

    await tester.tap(find.text('John Duka').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Category').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eating out'));
    await _settle(tester);
    final eatingOut = (await tester.runAsync(
      () => _category(db, 'eating_out'),
    ))!;
    final chosen = (await tester.runAsync(
      () => (db.select(
        db.transactions,
      )..where((t) => t.categoryOverrideId.equals(eatingOut))).getSingle(),
    ))!.id;
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    await tester.tap(find.text('Use for all'));
    await _settle(tester);

    final transport = (await tester.runAsync(
      () => _category(db, 'transport'),
    ))!;
    await tester.runAsync(
      () => DriftCategoriesRepository(db).setOverride(chosen, transport),
    );
    await _settle(tester);
    await tester.tap(find.text('Undo'));
    await _settle(tester);

    final (override, payeeCategory) = (await tester.runAsync(() async {
      final t = await (db.select(
        db.transactions,
      )..where((t) => t.id.equals(chosen))).getSingle();
      final p = await (db.select(
        db.payees,
      )..where((p) => p.id.equals(payee))).getSingle();
      return (t.categoryOverrideId, p.defaultCategoryId);
    }))!;
    expect(override, transport);
    expect(
      payeeCategory,
      await tester.runAsync(() => _category(db, 'shopping')),
    );
  });

  testAppWidgets('opening a sheet leaves other notes where they are', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => ScaffoldMessenger.of(context)
                      .showSnackBar(const SnackBar(content: Text('Saved.'))),
                  child: const Text('Save'),
                ),
                TextButton(
                  onPressed: () => showAppSheet<void>(
                    context: context,
                    builder: (_) =>
                        const SheetBody(title: 'A sheet', children: []),
                  ),
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('A sheet'), findsOneWidget);
    expect(find.text('Saved.'), findsOneWidget);
  });

  testAppWidgets('changing tab takes the note away', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() async {
      await _seed(db);
      await DriftOnboardingRepository(db).markComplete();
    });
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      db: db,
      overrides: [clockProvider.overrideWithValue(_now), _rules],
    );
    Finder tab(String label) => find.descendant(
      of: find.byType(PillNavigationBar),
      matching: find.text(label),
    );
    await tester.tap(tab('Activity'));
    await settleFrames(tester);

    await _choose(tester, 'Eating out');
    expect(find.text(_offer), findsOneWidget);
    await tester.tap(tab('Home'));
    await settleFrames(tester);
    expect(find.text(_offer), findsNothing);
  });
}
