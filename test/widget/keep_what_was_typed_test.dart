import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/app.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/domain/people/people.dart';
import 'package:pesaclarity/src/features/activity/presentation/add_transaction_sheet.dart';
import 'package:pesaclarity/src/features/backup/application/backup_providers.dart';
import 'package:pesaclarity/src/features/backup/data/key_value_store.dart';
import 'package:pesaclarity/src/features/people/application/people_providers.dart';
import 'package:pesaclarity/src/features/sales/presentation/records_sheets.dart';
import 'package:pesaclarity/src/routing/app_router.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';
import 'package:pesaclarity/src/shared/widgets/app_sheet.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../features/backup/backup_fakes.dart';
import '../features/balances/balances_harness.dart';
import '../helpers/test_app.dart';

// Forms that lost or wiped what the person typed: an empty "Set the
// balance" that set it to 0, a form sheet closed by a stray tap, and
// backups that waited for ever when their settings did not load.

/// A secure store whose next [failures] reads fail, as a phone's can.
class _FailingStore extends MemoryKeyValueStore {
  _FailingStore(this.failures);

  int failures;

  @override
  Future<String?> read(String key) async {
    if (failures > 0) {
      failures--;
      throw Exception('The key store is locked.');
    }
    return super.read(key);
  }
}

/// A sheet that fills its own fields: one as it is built, one once the
/// first frame is up, as an amount owed is once it loads, and one when a
/// choice is made, as a name follows an account type.
class _FillingSheet extends StatefulWidget {
  const _FillingSheet();

  @override
  State<_FillingSheet> createState() => _FillingSheetState();
}

class _FillingSheetState extends State<_FillingSheet> {
  final _note = TextEditingController(text: 'Rent for November');
  final _amount = TextEditingController();
  final _name = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    _amount.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_amount.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _amount.text = '1,500');
      });
    }
    return Form(
      child: SheetBody(
        title: 'Filled in',
        children: [
          TextFormField(key: const Key('filled-note'), controller: _note),
          TextFormField(key: const Key('filled-amount'), controller: _amount),
          TextFormField(key: const Key('filled-name'), controller: _name),
          TextButton(
            onPressed: () => setState(() => _name.text = 'Cash'),
            child: const Text('Cash'),
          ),
        ],
      ),
    );
  }
}

void main() {
  group('Set the balance', () {
    late AppDatabase db;
    late ScenarioAccounts ids;

    setUp(() async {
      db = openTestDatabase();
      ids = await seedScenario(db);
    });

    Future<List<TransactionRecord>> corrections(WidgetTester tester) async =>
        (await tester.runAsync(
          () =>
              (db.select(db.transactions)..where(
                    (t) => t.kind.equalsValue(TransactionKind.correction),
                  ))
                  .get(),
        ))!;

    Future<void> openSheet(WidgetTester tester) async {
      await pumpBalances(tester, db, AppRoutes.balances);
      await tester.tap(find.byKey(Key('balance-account-${ids.cash}')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('account-set-balance')));
      await settle(tester);
    }

    testAppWidgets('with nothing typed, changes nothing', (tester) async {
      await openSheet(tester);
      // Nothing typed is not 0: no correction is offered.
      expect(find.byKey(const Key('set-balance-correction')), findsNothing);

      await tester.tap(find.byKey(const Key('set-balance-save')));
      await settle(tester);
      expect(find.text('Enter an amount, such as 5,000.'), findsOneWidget);
      expect(find.byKey(const Key('set-balance-save')), findsOneWidget);
      expect(await corrections(tester), isEmpty);
    });

    testAppWidgets('0 typed on purpose sets it to 0', (tester) async {
      await openSheet(tester);
      await tester.enterText(find.byKey(const Key('set-balance-amount')), '0');
      await tester.pump();
      expect(find.byKey(const Key('set-balance-correction')), findsOneWidget);

      await tester.tap(find.byKey(const Key('set-balance-save')));
      await settle(tester);
      expect(find.byKey(const Key('set-balance-save')), findsNothing);
      expect((await corrections(tester)).single.balanceAfterMinor, 0);
    });
  });

  group('a form sheet', () {
    Future<void> openAdd(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final db = openTestDatabase();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 19)),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showAddTransactionSheet(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Add a transaction'), findsOneWidget);
    }

    Future<void> tapAbove(WidgetTester tester) async {
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
    }

    final amount = find.byKey(const Key('add-transaction-amount'));
    final ask = find.text('Discard what you typed?');

    testAppWidgets('with nothing typed, closes with a tap above it', (
      tester,
    ) async {
      await openAdd(tester);
      await tapAbove(tester);
      expect(ask, findsNothing);
      expect(find.text('Add a transaction'), findsNothing);
    });

    testAppWidgets('asks before a tap above it throws away what was typed', (
      tester,
    ) async {
      await openAdd(tester);
      await tester.enterText(amount, '1,250');
      await tester.pump();

      await tapAbove(tester);
      expect(ask, findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(find.text('Add a transaction'), findsOneWidget);
      expect(find.text('1,250'), findsOneWidget);

      await tapAbove(tester);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Add a transaction'), findsNothing);
    });

    testAppWidgets('asks before back or a swipe down throw it away', (
      tester,
    ) async {
      await openAdd(tester);
      await tester.enterText(amount, '1,250');
      await tester.pump();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(ask, findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();

      await tester.fling(
        find.text('Add a transaction'),
        const Offset(0, 500),
        2000,
      );
      await tester.pumpAndSettle();
      expect(ask, findsOneWidget);
      await tester.tap(find.text('Keep'));
      await tester.pumpAndSettle();
      expect(find.text('1,250'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(ask, findsOneWidget);
    });
  });

  group('a form sheet that fills its own fields', () {
    final ask = find.text('Discard what you typed?');

    Future<void> tapAbove(WidgetTester tester) async {
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
    }

    Future<void> openFilling(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: TextButton(
                  onPressed: () => showAppSheet<void>(
                    context: context,
                    builder: (_) => const _FillingSheet(),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Filled in'), findsOneWidget);
      expect(find.text('1,500'), findsOneWidget);
    }

    testAppWidgets('with only what it filled in, closes without asking', (
      tester,
    ) async {
      await openFilling(tester);
      await tester.tap(find.text('Cash').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, 'Cash'), findsOneWidget);

      await tapAbove(tester);
      expect(ask, findsNothing);
      expect(find.text('Filled in'), findsNothing);
    });

    testAppWidgets('asks once the person types over what it filled in', (
      tester,
    ) async {
      await openFilling(tester);
      await tester.enterText(find.byKey(const Key('filled-amount')), '1,200');
      await tester.pump();

      await tapAbove(tester);
      expect(ask, findsOneWidget);
      await tester.tap(find.text('Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Filled in'), findsNothing);
    });

    testAppWidgets('Got paid with the amount owed filled in, nothing typed, '
        'closes without asking', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final db = openTestDatabase();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 19)),
            customersProvider.overrideWith(
              (ref) async => const [
                CustomerAccount(
                  name: 'AMANI WANJIRU',
                  owedMinor: 150000,
                  overTwoWeeksMinor: 0,
                  history: [],
                ),
              ],
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.light,
            home: Consumer(
              // A customer's page has their account loaded already.
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: ref.watch(customersProvider).hasValue
                      ? TextButton(
                          onPressed: () => showGotPaidSheet(
                            context,
                            customer: 'AMANI WANJIRU',
                          ),
                          child: const Text('Open'),
                        )
                      : const Text('loading'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Got paid'), findsOneWidget);
      final field = tester.widget<EditableText>(
        find.descendant(
          of: find.byKey(const Key('got-paid-amount')),
          matching: find.byType(EditableText),
        ),
      );
      expect(field.controller.text, '1,500');

      await tapAbove(tester);
      expect(ask, findsNothing);
      expect(find.text('Got paid'), findsNothing);
    });
  });

  testAppWidgets('backups say when their settings do not load, and try '
      'again', (tester) async {
    final store = _FailingStore(1000);
    final db = openTestDatabase();
    await tester.runAsync(() => DriftOnboardingRepository(db).markComplete());
    await pumpApp(
      tester,
      db: db,
      overrides: [
        backupKeyValueStoreProvider.overrideWithValue(store),
        documentStorageProvider.overrideWithValue(FakeDocumentStorage()),
        fileSharerProvider.overrideWithValue(FakeFileSharer()),
        documentPrinterProvider.overrideWithValue(FakeDocumentPrinter()),
      ],
    );
    ProviderScope.containerOf(tester.element(find.byType(PesaClarityApp)))
        .read(appRouterProvider)
        .go(AppRoutes.backup);
    // Not a spinner for good: the error, also while it tries again by
    // itself.
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Backup settings could not load.'), findsOneWidget);
    }

    store.failures = 0;
    await tester.tap(find.text('Try again'));
    await settleFrames(tester);
    expect(find.text('Backup settings could not load.'), findsNothing);
    expect(find.text('BACK UP TO'), findsOneWidget);
  });
}
