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
import 'package:pesaclarity/src/features/payees/presentation/payees_screen.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Saturday 28 November 2026, 12:00 EAT.
DateTime _now() => DateTime.utc(2026, 11, 28, 9);

/// JOHN KAMAU on 0700***001, not named, sorted as rent by hand; and John
/// Kamau, named, on 0700***002, with two payments not sorted. Every name
/// and number is made up.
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
  final rent = await (db.select(
    db.categories,
  )..where((c) => c.key.equals('rent'))).getSingle();
  final john = await db
      .into(db.payees)
      .insert(PayeesCompanion.insert(displayName: 'John Kamau'));
  await db
      .into(db.payeeIdentifiers)
      .insert(
        PayeeIdentifiersCompanion.insert(
          payeeId: john,
          kind: PayeeIdentifierKind.phone,
          value: '0700***002',
        ),
      );
  Future<void> sent(String phone, int day, {int? setByHand, int? payee}) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: DateTime.utc(2026, 11, day, 6),
          amountMinor: 150000,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.sent),
          source: TransactionSource.sms,
          payeeId: Value(payee),
          counterpartyName: const Value('JOHN KAMAU'),
          counterpartyKind: const Value(PayeeIdentifierKind.phone),
          counterpartyValue: Value(phone),
          categoryOverrideId: Value(setByHand),
        ),
      );
  await sent('0700***001', 20, setByHand: rent.id);
  await sent('0700***002', 28, payee: john);
  await sent('0700***002', 27, payee: john);
  return john;
}

Future<void> _pump(WidgetTester tester, AppDatabase db, Widget home) async {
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
      child: MaterialApp(theme: AppTheme.light, home: home),
    ),
  );
  await _settle(tester);
}

/// Lets the database's reads and writes run and the screens follow them.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

/// [_settle] until [finder] finds what a tap's work ends with: "Same
/// person?" reads both payees before it opens, and a merge or a split
/// writes several tables, which can take more than one turn of the loop.
Future<void> _until(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 50 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
  await _settle(tester);
}

Future<List<String>> _numbersOf(AppDatabase db, int payee) async => [
  for (final r in await (db.select(
    db.payeeIdentifiers,
  )..where((r) => r.payeeId.equals(payee))).get())
    r.value,
]..sort();

/// Accepts the namesake's category on John Kamau's payment today, and
/// waits for [then].
Future<void> _accept(WidgetTester tester, Finder then) async {
  await tester.tap(find.text('Rent and housing? 60%').first);
  await tester.pumpAndSettle();
  expect(
    find.textContaining('Same name as JOHN KAMAU on 0700 ••• 001'),
    findsOneWidget,
  );
  await tester.tap(find.byKey(const Key('category-accept')));
  await _until(tester, then);
}

void main() {
  testAppWidgets('taking a namesake\'s category asks "Same person?", and '
      'Same person makes them one payee, with Undo', (tester) async {
    final db = openTestDatabase();
    final john = (await tester.runAsync(() => _seed(db)))!;
    await _pump(tester, db, const ActivityScreen());

    await _accept(tester, find.text('Same person?'));
    expect(find.text('Same person?'), findsOneWidget);
    expect(
      find.text(
        'Two payees are called John Kamau. Only you know if they are one '
        'person.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('0700 ••• 001 · 1 transaction · Rent and housing'),
      findsOneWidget,
    );
    expect(
      find.text('0700 ••• 002 · 2 transactions · Uncategorised'),
      findsOneWidget,
    );
    expect(
      find.text(
        'If they are, both numbers become one payee, John Kamau. Their '
        'transactions show together and take Rent and housing, and so do '
        'new messages from either number.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('You can split them again from the payee.'),
      findsOneWidget,
    );
    // Not "Use for all" while it asks.
    expect(find.text('Use for all'), findsNothing);

    await tester.tap(find.byKey(const Key('same-person')));
    await _until(tester, find.text('John Kamau now has 2 numbers.'));
    expect(find.text('Same person?'), findsNothing);
    expect(find.text('John Kamau now has 2 numbers.'), findsOneWidget);
    expect(await tester.runAsync(() => _numbersOf(db, john)), [
      '0700***001',
      '0700***002',
    ]);
    // Their other payment takes the category too.
    expect(find.text('Rent and housing? 60%'), findsNothing);

    await tester.tap(find.text('Undo'));
    await _until(tester, find.text('Put back as it was.'));
    expect(find.text('Put back as it was.'), findsOneWidget);
    expect(await tester.runAsync(() => _numbersOf(db, john)), ['0700***002']);
  });

  testAppWidgets('the row\'s tick asks too; choosing another category does '
      'not', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const ActivityScreen());

    await tester.tap(find.byTooltip('Accept Rent and housing').first);
    await _until(tester, find.text('Same person?'));
    expect(find.text('Same person?'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await _settle(tester);
    expect(find.text('Same person?'), findsNothing);

    await tester.tap(find.text('Rent and housing? 60%').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('category-change')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Eating out'));
    await _until(
      tester,
      find.text('Use Eating out for all John Kamau transactions?'),
    );
    expect(find.text('Same person?'), findsNothing);
    expect(
      find.text('Use Eating out for all John Kamau transactions?'),
      findsOneWidget,
    );
  });

  testAppWidgets('"Someone else" is remembered: Use for all is offered as '
      'before, and the pair is not asked about again', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pump(tester, db, const ActivityScreen());

    await _accept(tester, find.byKey(const Key('someone-else')));
    await tester.tap(find.byKey(const Key('someone-else')));
    await _until(
      tester,
      find.text('Use Rent and housing for all John Kamau transactions?'),
    );
    expect(find.text('Same person?'), findsNothing);
    expect(
      find.text('Use Rent and housing for all John Kamau transactions?'),
      findsOneWidget,
    );
    expect(
      await tester.runAsync(() => db.select(db.payeesApart).get()),
      hasLength(1),
    );

    await _accept(
      tester,
      find.text('Use Rent and housing for all John Kamau transactions?'),
    );
    expect(find.text('Same person?'), findsNothing);
    expect(
      find.text('Use Rent and housing for all John Kamau transactions?'),
      findsOneWidget,
    );
  });

  testAppWidgets('the payee sheet lists its numbers and offers "Same person?", '
      'and a number that joined can be split off again', (tester) async {
    final db = openTestDatabase();
    final john = (await tester.runAsync(() => _seed(db)))!;
    final before = await tester.runAsync(
      () => db.select(db.transactions).get(),
    );
    await _pump(tester, db, const PayeesScreen());

    await tester.tap(find.text('John Kamau'));
    await _until(tester, find.text('Also called JOHN KAMAU'));
    expect(find.text('NUMBERS'), findsOneWidget);
    expect(find.text('0700 ••• 002'), findsOneWidget);
    expect(find.text('2 transactions'), findsOneWidget);
    expect(find.text('Also called JOHN KAMAU'), findsOneWidget);
    expect(find.text('Split off'), findsNothing);

    await tester.tap(find.text('Same person?'));
    await _until(tester, find.byKey(const Key('same-person')));
    // On the sheet that asks, and on the payee's sheet under it.
    expect(find.text('Same person?'), findsNWidgets(2));
    expect(
      find.text('0700 ••• 001 · 1 transaction · Rent and housing'),
      findsNWidgets(2),
    );
    await tester.tap(find.byKey(const Key('same-person')));
    await _until(tester, find.text('John Kamau now has 2 numbers.'));
    // The payee is not what its sheet opened with: the sheet has closed.
    expect(find.text('Edit payee'), findsNothing);
    expect(find.text('John Kamau now has 2 numbers.'), findsOneWidget);

    await tester.tap(find.text('John Kamau'));
    await _until(tester, find.text('0700 ••• 001'));
    expect(find.text('0700 ••• 001'), findsOneWidget);
    expect(find.text('Also called JOHN KAMAU'), findsNothing);
    expect(find.text('Split off'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('payee-category')),
        matching: find.text('Rent and housing'),
      ),
      findsWidgets,
    );

    await tester.tap(find.text('Split off'));
    await _until(tester, find.text('It stops being John Kamau.'));
    expect(find.text('Split off 0700 ••• 001?'), findsOneWidget);
    expect(find.text('It stops being John Kamau.'), findsOneWidget);
    expect(
      find.text(
        'Its 1 transaction goes back to the name its message prints, '
        'JOHN KAMAU, to be named again. It stays Rent and housing.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('split-off')));
    await _until(tester, find.text('0700 ••• 001 is no longer John Kamau.'));
    expect(find.text('Edit payee'), findsNothing);
    expect(find.text('0700 ••• 001 is no longer John Kamau.'), findsOneWidget);
    expect(await tester.runAsync(() => _numbersOf(db, john)), ['0700***002']);
    expect(
      await tester.runAsync(() => db.select(db.transactions).get()),
      before,
    );
  });
}
