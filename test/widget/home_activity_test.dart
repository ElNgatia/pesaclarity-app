import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/ledger/activity_feed.dart';
import 'package:pesaclarity/src/features/activity/presentation/activity_screen.dart';
import 'package:pesaclarity/src/features/statements/data/pdf_text_extractor.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/statement_samples.dart';
import '../helpers/test_app.dart';

/// Wednesday 28 October 2026, 08:00 EAT.
DateTime _now() => DateTime.utc(2026, 10, 28, 5);

/// A Nairobi wall-clock time as UTC.
DateTime _eat(int day, int hour, [int minute = 0]) =>
    DateTime.utc(2026, 10, day, hour - 3, minute);

Future<void> _seed(AppDatabase db) async {
  Future<int> account(String name, AccountType type, {int opening = 0}) => db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: name,
          type: type,
          openingDate: DateTime.utc(2026, 9),
          openingBalanceMinor: Value(opening),
        ),
      );
  Future<int> category(String key) async => (await (db.select(
    db.categories,
  )..where((c) => c.key.equals(key))).getSingle()).id;

  final mpesa = await account('M-Pesa', AccountType.mpesa);
  // A known opening: a bank balance nobody knows keeps runway hidden.
  final bank = await account('I&M', AccountType.bank, opening: 1000000);

  Future<int> add(TransactionsCompanion t) =>
      db.into(db.transactions).insert(t);

  await add(
    TransactionsCompanion.insert(
      accountId: mpesa,
      occurredAt: _eat(28, 7),
      amountMinor: 144000,
      direction: TransactionDirection.outflow,
      kind: const Value(TransactionKind.till),
      source: TransactionSource.sms,
      counterpartyName: const Value('Naivas Juja City'),
      categoryOverrideId: Value(await category('groceries')),
    ),
  );
  final out = await add(
    TransactionsCompanion.insert(
      accountId: bank,
      occurredAt: _eat(28, 6),
      amountMinor: 200000,
      direction: TransactionDirection.outflow,
      kind: const Value(TransactionKind.bank),
      source: TransactionSource.sms,
    ),
  );
  final into = await add(
    TransactionsCompanion.insert(
      accountId: mpesa,
      occurredAt: _eat(28, 6, 2),
      amountMinor: 200000,
      direction: TransactionDirection.inflow,
      kind: const Value(TransactionKind.received),
      source: TransactionSource.sms,
      transferPairId: Value(out),
    ),
  );
  await (db.update(db.transactions)..where((t) => t.id.equals(out))).write(
    TransactionsCompanion(transferPairId: Value(into)),
  );
  await add(
    TransactionsCompanion.insert(
      accountId: bank,
      occurredAt: _eat(27, 9),
      amountMinor: 250000,
      direction: TransactionDirection.inflow,
      kind: const Value(TransactionKind.bank),
      source: TransactionSource.sms,
      counterpartyName: const Value('Employer Ltd'),
      categoryOverrideId: Value(await category('salary')),
    ),
  );
  await add(
    TransactionsCompanion.insert(
      accountId: mpesa,
      occurredAt: _eat(27, 18),
      amountMinor: 35000,
      direction: TransactionDirection.outflow,
      kind: const Value(TransactionKind.sent),
      source: TransactionSource.sms,
      counterpartyKind: const Value(PayeeIdentifierKind.phone),
      counterpartyValue: const Value('0700***000'),
    ),
  );
}

/// Builds with a PDF engine (Play) or without one (F-Droid), whichever the
/// checkout has, so pin it per test.
final _withPdfEngine = pdfTextExtractorProvider.overrideWithValue(
  FakePdfTextExtractor(const {}),
);
final _withoutPdfEngine = pdfTextExtractorProvider.overrideWithValue(null);

Future<void> _pumpActivity(
  WidgetTester tester,
  AppDatabase db, {
  ActivityFilter filter = const ActivityFilter(),
}) async {
  // Tall enough that the whole feed is built.
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(_now),
      ],
      child: MaterialApp(
        theme: AppTheme.light,
        home: ActivityScreen(initialFilter: filter),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testAppWidgets('Activity groups by day with weekly in and out', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pumpActivity(tester, db);

    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('YESTERDAY'), findsOneWidget);
    expect(find.text('Naivas Juja City'), findsOneWidget);
    expect(findDetailLine('Groceries and household · M-Pesa'), findsOneWidget);
    expect(find.text('-1,440'), findsOneWidget);

    // The transfer shows once, as not spending. Paired by amount and time
    // alone, it asks whether it was a move between the person's accounts
    // (decision 0030).
    expect(find.text('I&M → M-Pesa'), findsOneWidget);
    expect(find.text('Was this a move between your accounts?'), findsOneWidget);

    // Weekly totals: groceries and the unnamed send out, salary in.
    expect(find.text('1,790'), findsOneWidget);
    expect(find.text('+2,500'), findsWidgets);

    expect(find.text('0700***000'), findsOneWidget);
    expect(find.text('Tap to name this payee'), findsOneWidget);
  });

  testAppWidgets('Activity filters by type, account and search', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pumpActivity(tester, db);

    Future<void> show(String type) async {
      await tester.tap(find.byKey(const Key('activity-types')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key('activity-type-$type')));
      await tester.pumpAndSettle();
    }

    await show('spending');
    expect(find.text('I&M → M-Pesa'), findsNothing);
    expect(find.text('Employer Ltd'), findsNothing);
    expect(find.text('Naivas Juja City'), findsOneWidget);

    await show('all');
    await tester.tap(find.byKey(const Key('activity-accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('I&M').last);
    await tester.pumpAndSettle();
    // The menu shows the chosen account.
    expect(
      find.descendant(
        of: find.byKey(const Key('activity-accounts')),
        matching: find.text('I&M'),
      ),
      findsOneWidget,
    );
    expect(find.text('Naivas Juja City'), findsNothing);
    expect(find.text('Employer Ltd'), findsOneWidget);

    await tester.tap(find.byKey(const Key('activity-accounts')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('activity-account-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'naivas');
    await tester.pumpAndSettle();
    // The row, and the payee suggested under the search field.
    expect(find.text('Naivas Juja City'), findsNWidgets(2));
    expect(
      find.byKey(const Key('search-payee-Naivas Juja City')),
      findsOneWidget,
    );
    expect(find.text('Employer Ltd'), findsNothing);
  });

  testAppWidgets('Activity opens on one category and can show them all', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    final groceries = await tester.runAsync(
      () => (db.select(
        db.categories,
      )..where((c) => c.key.equals('groceries'))).getSingle(),
    );
    await _pumpActivity(
      tester,
      db,
      filter: ActivityFilter(categoryId: groceries!.id),
    );

    expect(find.byKey(const Key('activity-category')), findsOneWidget);
    expect(find.text('Naivas Juja City'), findsOneWidget);
    expect(find.text('Employer Ltd'), findsNothing);

    await tester.tap(find.byTooltip('Show all categories'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('activity-category')), findsNothing);
    expect(find.text('Employer Ltd'), findsOneWidget);
  });

  testAppWidgets('naming an unknown number updates the feed', (tester) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await _pumpActivity(tester, db);

    await tester.tap(find.text('Tap to name this payee'));
    await tester.pumpAndSettle();
    await tester.enterText(fieldLabelled('Name'), 'John');
    // Save turns on once there is a name.
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(find.text('Tap to name this payee'), findsNothing);
    expect(find.text('John'), findsOneWidget);
  });

  testAppWidgets('a guessed move asks once: Yes keeps it, No undoes it', (
    tester,
  ) async {
    for (final yes in [true, false]) {
      final db = openTestDatabase();
      await tester.runAsync(() => _seed(db));
      await _pumpActivity(tester, db);
      const question = 'Was this a move between your accounts?';
      expect(find.text(question), findsOneWidget);

      await tester.tap(find.text('I&M → M-Pesa'));
      await tester.pumpAndSettle();
      // The own transfer's sheet asks, in place of Unmatch.
      expect(find.byKey(const Key('own-transfer-unmatch')), findsNothing);
      await tester.tap(find.byKey(Key(yes ? 'own-move-yes' : 'own-move-no')));
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
      }

      expect(find.text(question), findsNothing);
      expect(
        find.text('Own transfer · not spending'),
        yes ? findsOneWidget : findsNothing,
      );
      expect(find.text('I&M → M-Pesa'), yes ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testAppWidgets('+ adds a transaction that shows in Activity', (tester) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      overrides: [clockProvider.overrideWithValue(_now), _withPdfEngine],
    );
    await finishOnboarding(tester);

    await tester.tap(find.byTooltip('Add or import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a transaction'));
    await tester.pumpAndSettle();
    await tester.enterText(fieldLabelled('Amount'), '250');
    await tester.enterText(fieldLabelled('Paid to'), 'John');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(PillNavigationBar),
        matching: find.text('Activity'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('John'), findsOneWidget);
    expect(find.text('-250'), findsOneWidget);
  });

  testAppWidgets('+ routes statement import to its screen', (tester) async {
    await pumpApp(tester, db: openTestDatabase(), overrides: [_withPdfEngine]);
    await finishOnboarding(tester);

    await tester.tap(find.byTooltip('Add or import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Import a statement'));
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('Choose a PDF'));
    expect(find.text('Choose a PDF'), findsOneWidget);
  });

  testAppWidgets('without a PDF engine, + adds a transaction straight away', (
    tester,
  ) async {
    await pumpApp(
      tester,
      db: openTestDatabase(),
      overrides: [_withoutPdfEngine],
    );
    await finishOnboarding(tester);

    expect(find.byTooltip('Add or import'), findsNothing);
    await tester.tap(find.byTooltip('Add a transaction'));
    await tester.pumpAndSettle();
    expect(find.text('Import a statement'), findsNothing);
    expect(fieldLabelled('Amount'), findsOneWidget);
  });

  testAppWidgets('Home\'s month numbers open Activity filtered', (
    tester,
  ) async {
    final db = openTestDatabase();
    await tester.runAsync(() => _seed(db));
    await pumpApp(
      tester,
      db: db,
      overrides: [clockProvider.overrideWithValue(_now)],
    );
    await finishOnboarding(tester);

    // Runway and the forecast are in Insights › Your month.
    await openYourMonth(tester);
    await scrollTo(tester, find.textContaining('By month-end'));
    expect(find.textContaining('By month-end'), findsOneWidget);
    await tapText(tester, 'Runway at this pace');

    expect(find.text('Search payee, amount, note'), findsOneWidget);
    expect(find.text('30 Sep – 28 Oct'), findsOneWidget);
    expect(find.text('Employer Ltd'), findsNothing);
    expect(find.text('Naivas Juja City'), findsOneWidget);
  });
}
