// Edit and Delete on a transaction typed in by hand, and what a message's
// row says instead (decision 0036). Synthetic names and numbers only.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/loan_links_repository.dart';
import 'package:pesaclarity/src/data/repositories/tags_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/categoriser/rule_categoriser.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/categoriser/application/categoriser_providers.dart';
import 'package:pesaclarity/src/features/categoriser/data/model_store.dart';
import 'package:pesaclarity/src/features/payees/presentation/transaction_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Thursday 19 November 2026, 09:30 in Nairobi.
DateTime _now() => DateTime.utc(2026, 11, 19, 6, 30);

Future<int> _account(AppDatabase db, String name, AccountType type) => db
    .into(db.accounts)
    .insert(
      AccountsCompanion.insert(
        name: name,
        type: type,
        openingDate: DateTime.utc(2026, 9),
      ),
    );

/// Mama Mboga, 5,000 typed for 500, this morning.
Future<int> _typedIn(AppDatabase db) async =>
    DriftTransactionsRepository(db).add(
      TransactionsCompanion.insert(
        accountId: await _account(db, 'Cash', AccountType.cash),
        occurredAt: DateTime.utc(2026, 11, 19, 5, 15),
        amountMinor: 500000,
        direction: TransactionDirection.outflow,
        source: TransactionSource.manual,
        counterpartyName: const Value('Mama Mboga'),
      ),
    );

Future<void> _pump(WidgetTester tester, AppDatabase db, int id) async {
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
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showTransactionSheet(context, id),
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
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }
}

Future<TransactionRecord?> _row(WidgetTester tester, AppDatabase db, int id) =>
    tester.runAsync<TransactionRecord?>(
      () => (db.select(
        db.transactions,
      )..where((t) => t.id.equals(id))).getSingleOrNull(),
    );

void main() {
  testAppWidgets('typed in by hand: Edit opens the add form filled in and '
      'saves over it', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(() => _typedIn(db)))!;
    await _pump(tester, db, id);

    expect(find.textContaining('Added by hand'), findsOneWidget);
    expect(find.byKey(const Key('transaction-source-note')), findsNothing);
    await tester.tap(find.byKey(const Key('transaction-edit')));
    await _settle(tester);

    expect(find.text('Edit transaction'), findsOneWidget);
    expect(find.text('Save changes'), findsOneWidget);
    final amount = find.descendant(
      of: find.byKey(const Key('add-transaction-amount')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(amount).controller!.text, '5,000');
    expect(find.widgetWithText(TextField, 'Mama Mboga'), findsOneWidget);

    await tester.enterText(amount, '500');
    await tester.tap(find.text('Save changes'));
    await _settle(tester);

    expect(find.text('Edit transaction'), findsNothing);
    expect(find.text('-500'), findsOneWidget);
    final saved = (await _row(tester, db, id))!;
    expect(saved.amountMinor, 50000);
    expect(
      saved.occurredAt.isAtSameMomentAs(DateTime.utc(2026, 11, 19, 5, 15)),
      isTrue,
    );
    expect(saved.source, TransactionSource.manual);
  });

  testAppWidgets('Delete asks first, then offers Undo for ten seconds; Undo '
      'puts it back with its tags', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(() async {
      final id = await _typedIn(db);
      final tags = DriftTagsRepository(db);
      await tags.tag(id, await tags.findOrCreate('market'));
      return id;
    }))!;
    await _pump(tester, db, id);

    await tester.tap(find.byKey(const Key('transaction-delete')));
    await _settle(tester);
    expect(find.text('Delete Mama Mboga?'), findsOneWidget);
    expect(
      find.text(
        "5,000 from Cash on 19 Nov. It leaves your totals and Cash's "
        'balance. You can bring it back from Recently deleted for 30 days.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Keep'));
    await _settle(tester);
    expect(await _row(tester, db, id), isNotNull);

    await tester.tap(find.byKey(const Key('transaction-delete')));
    await _settle(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await _settle(tester);
    expect(await _row(tester, db, id), isNull);
    expect(find.text('Deleted Mama Mboga.'), findsOneWidget);
    final note = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(note.duration, const Duration(seconds: 10));
    expect(note.persist, isFalse);
    // A note from the theme, as every note is: no colours of its own.
    expect(note.backgroundColor, isNull);
    expect(note.action!.textColor, isNull);

    await tester.tap(find.text('Undo'));
    await _settle(tester);
    expect((await _row(tester, db, id))!.amountMinor, 500000);
    final tags = await tester.runAsync(
      () => DriftTagsRepository(db).tagsOf(id),
    );
    expect(tags!.map((t) => t.name), ['market']);
  });

  testAppWidgets('deleting the money lent from it names the loan', (
    tester,
  ) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(() async {
      final id = await _typedIn(db);
      await DriftLoanLinksRepository(db).lend(
        id,
        person: 'Test Grace',
        amountMinor: 500000,
        lentOn: CalendarDate(2026, 11, 19),
      );
      return id;
    }))!;
    await _pump(tester, db, id);

    await tester.tap(find.byKey(const Key('transaction-delete')));
    await _settle(tester);
    expect(
      find.textContaining('The loan to Test Grace goes with it.'),
      findsOneWidget,
    );
  });

  testAppWidgets('read from a message: no Edit or Delete, and the sheet says '
      'why', (tester) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(
      () async => DriftTransactionsRepository(db).add(
        TransactionsCompanion.insert(
          accountId: await _account(db, 'M-Pesa', AccountType.mpesa),
          occurredAt: DateTime.utc(2026, 11, 18, 17, 15),
          amountMinor: 320000,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.till),
          source: TransactionSource.sms,
          counterpartyName: const Value('KAHAWA CORNER CAFE'),
          receiptNo: const Value('TKR0000001'),
          messageHash: const Value('made-up-hash-1'),
        ),
      ),
    ))!;
    await _pump(tester, db, id);

    expect(find.byKey(const Key('transaction-edit')), findsNothing);
    expect(find.byKey(const Key('transaction-delete')), findsNothing);
    expect(find.textContaining('Added by hand'), findsNothing);
    expect(
      find.text(
        "From M-Pesa's message, so its amount and date stay as the message "
        'says.',
      ),
      findsOneWidget,
    );
  });
}
