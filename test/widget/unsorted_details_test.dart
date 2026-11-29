// A transaction not sorted yet opens a quick sheet (a suggested category to
// accept, or a payee to name) with a Details link to its full sheet, where
// its date, account, receipt and own money show and it can be sorted too.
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
import 'package:pesaclarity/src/features/payees/presentation/payee_sheet.dart';
import 'package:pesaclarity/src/features/payees/presentation/transaction_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../helpers/test_app.dart';

/// Wednesday 28 October 2026, 08:00 EAT.
DateTime _now() => DateTime.utc(2026, 10, 28, 5);

/// A till payment the rules suggest a category for, and money sent to a
/// number with no name yet.
Future<({int till, int sent})> _seed(AppDatabase db) async {
  final mpesa = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026, 9),
        ),
      );
  final till = await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: DateTime.utc(2026, 10, 28, 4),
          amountMinor: 144000,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.till),
          source: TransactionSource.sms,
          receiptNo: const Value('TJK0000001'),
          counterpartyName: const Value('Naivas Juja City'),
          counterpartyKind: const Value(PayeeIdentifierKind.till),
          counterpartyValue: const Value('000123'),
        ),
      );
  final sent = await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: DateTime.utc(2026, 10, 27, 15),
          amountMinor: 35000,
          direction: TransactionDirection.outflow,
          kind: const Value(TransactionKind.sent),
          source: TransactionSource.sms,
          counterpartyKind: const Value(PayeeIdentifierKind.phone),
          counterpartyValue: const Value('0700***000'),
        ),
      );
  return (till: till, sent: sent);
}

Future<(AppDatabase, ({int till, int sent}))> _pump(WidgetTester tester) async {
  final db = openTestDatabase();
  final ids = (await tester.runAsync(() => _seed(db)))!;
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
  await _settle(tester);
  return (db, ids);
}

/// Lets the database answer between frames, then the sheets finish
/// moving.
Future<void> _settle(WidgetTester tester) async {
  await settleFrames(tester);
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
}

/// The full sheet on screen, which must be [transactionId]'s and the only
/// sheet open.
void _expectFullSheetOf(WidgetTester tester, int transactionId) {
  expect(
    tester.widget<TransactionSheet>(find.byType(TransactionSheet)),
    isA<TransactionSheet>().having(
      (s) => s.transactionId,
      'transactionId',
      transactionId,
    ),
  );
  expect(find.byType(BottomSheet), findsOneWidget);
}

Future<void> _closeSheet(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Close').last);
  await _settle(tester);
}

void main() {
  testAppWidgets('Details on a suggested category opens the full sheet, '
      'where it can be sorted', (tester) async {
    final (db, ids) = await _pump(tester);

    await tester.tap(find.text('Naivas Juja City'));
    await _settle(tester);
    expect(find.byKey(const Key('category-accept')), findsOneWidget);
    await tester.tap(find.byKey(const Key('category-details')));
    await _settle(tester);

    _expectFullSheetOf(tester, ids.till);
    expect(find.byKey(const Key('category-accept')), findsNothing);
    expect(find.text('Receipt TJK0000001'), findsOneWidget);

    await tester.tap(find.text('Category'));
    await _settle(tester);
    expect(find.text('Choose a category'), findsOneWidget);
    await tester.tap(find.text('Eating out'));
    await _settle(tester);
    expect(find.textContaining('Eating out · Set for this'), findsOneWidget);

    await _closeSheet(tester);
    expect(findDetailLine('Eating out · M-Pesa'), findsOneWidget);
    final row = await tester.runAsync(
      () => (db.select(
        db.transactions,
      )..where((t) => t.id.equals(ids.till))).getSingle(),
    );
    final eatingOut = await tester.runAsync(
      () => (db.select(
        db.categories,
      )..where((c) => c.key.equals('eating_out'))).getSingle(),
    );
    expect(row!.categoryOverrideId, eatingOut!.id);
  });

  testAppWidgets('Details on "Name this payee" opens the full sheet, where '
      'the payee can be named', (tester) async {
    final (db, ids) = await _pump(tester);

    await tester.tap(find.text('Tap to name this payee'));
    await _settle(tester);
    expect(find.text('Name this payee'), findsOneWidget);
    await tester.tap(find.byKey(const Key('payee-details')));
    await _settle(tester);

    _expectFullSheetOf(tester, ids.sent);
    expect(find.text('Name this payee'), findsNothing);

    // Named from the full sheet, whose payee sheet has no Details link of
    // its own: the full sheet is already open.
    await tester.tap(
      find.descendant(
        of: find.byType(TransactionSheet),
        matching: find.text('Tap to name this payee'),
      ),
    );
    await _settle(tester);
    expect(find.byType(PayeeSheet), findsOneWidget);
    expect(find.byKey(const Key('payee-details')), findsNothing);
    await tester.enterText(fieldLabelled('Name'), 'Mama Wanjiku');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await _settle(tester);
    expect(find.byType(PayeeSheet), findsNothing);
    expect(find.text('Mama Wanjiku'), findsWidgets);

    await _closeSheet(tester);
    expect(find.text('Tap to name this payee'), findsNothing);
    expect(find.text('Mama Wanjiku'), findsOneWidget);
    final payees = await tester.runAsync(() => db.select(db.payees).get());
    expect(payees!.map((p) => p.displayName), ['Mama Wanjiku']);
  });
}
