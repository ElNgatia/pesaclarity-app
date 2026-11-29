import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/accounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/day_closes_repository.dart';
import 'package:pesaclarity/src/data/repositories/journal_repository.dart';
import 'package:pesaclarity/src/data/repositories/sales_repository.dart';
import 'package:pesaclarity/src/domain/books/business_report.dart';
import 'package:pesaclarity/src/domain/spaces/space_categories.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/books/application/books_providers.dart';
import 'package:pesaclarity/src/features/close/application/close_day_providers.dart';
import 'package:pesaclarity/src/features/close/presentation/close_day_screen.dart';
import 'package:pesaclarity/src/features/people/application/people_providers.dart';
import 'package:pesaclarity/src/features/sales/application/sales_providers.dart';
import 'package:pesaclarity/src/features/spaces/application/business_setup_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../../domain/fixtures.dart';
import '../../helpers/test_app.dart';

void main() {
  late AppDatabase db;
  late int cash;
  late int mpesa;
  final now = eat(2026, 11, 5, 19);

  setUp(() async {
    db = openTestDatabase();
    cash = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'Cash',
            type: AccountType.cash,
            openingDate: eat(2026, 11, 1, 0),
            openingBalanceMinor: const Value(100000),
          ),
        );
    mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: eat(2026, 11, 1, 0),
          ),
        );
  });

  List<Override> overrides() => [
    appDatabaseProvider.overrideWithValue(db),
    clockProvider.overrideWithValue(() => now),
  ];

  ProviderContainer container() {
    final c = ProviderContainer(overrides: overrides());
    addTearDown(c.dispose);
    return c;
  }

  Future<int> tx(int account, int amount, int hour, {bool inflow = true}) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: account,
          occurredAt: eat(2026, 11, 5, hour),
          amountMinor: amount,
          direction: inflow
              ? TransactionDirection.inflow
              : TransactionDirection.outflow,
          kind: const Value(TransactionKind.received),
          source: TransactionSource.sms,
          counterpartyName: const Value('Mary N.'),
        ),
      );

  test('the drawer: start, plus cash in, less cash out', () async {
    final c = container();
    await tx(cash, 80000, 10);
    await tx(cash, 25000, 11, inflow: false);
    final day = await c.read(todayCashProvider.future);
    expect(day.startMinor, 100000);
    expect(day.inMinor, 80000);
    expect(day.outMinor, 25000);
    expect(day.expectedMinor, 155000);
  });

  test(
    'on the day the records start, the drawer starts with its float',
    () async {
      final shop = openTestDatabase();
      var at = eat(2026, 11, 5, 8);
      final c = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(shop),
          clockProvider.overrideWithValue(() => at),
        ],
      );
      addTearDown(c.dispose);
      await c.read(businessSetupProvider.future);
      await c
          .read(businessSetupProvider.notifier)
          .startRecords(cashMinor: 200000, accounts: const {});
      at = eat(2026, 11, 5);
      await c.read(salesControllerProvider).sell([
        const SalePart(SalePaymentMethod.cash, 300000),
      ]);
      at = eat(2026, 11, 5, 19);

      final day = await c.read(todayCashProvider.future);
      expect((day.startMinor, day.expectedMinor), (200000, 500000));

      // Counted as it should be: no difference to book, so no money that is
      // not there.
      await c
          .read(salesControllerProvider)
          .bookCashDifference(500000 - day.expectedMinor);
      final opening = (await DriftAccountsRepository(shop).openings()).single;
      final journal = await JournalRepository(shop, clock: () => at).read();
      expect(
        journal.heldAt(opening, at: at.add(const Duration(seconds: 1))),
        500000,
      );
    },
  );

  test(
    'a drawer opened during the day counts its cash from its opening',
    () async {
      final c = container();
      // A second drawer added at 13:00 holding KES 2,000, which already
      // holds the KES 500 that came in on it at 10:00.
      final drawer = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'Drawer',
              type: AccountType.cash,
              openingDate: eat(2026, 11, 5, 13),
              openingBalanceMinor: const Value(200000),
            ),
          );
      await tx(drawer, 50000, 10);
      await tx(drawer, 30000, 15);

      final day = await c.read(todayCashProvider.future);
      expect((day.startMinor, day.inMinor), (300000, 30000));
      final journal = await JournalRepository(db, clock: () => now).read();
      final held = [
        for (final o in await DriftAccountsRepository(db).openings())
          if (o.id == cash || o.id == drawer) journal.heldAt(o, at: now),
      ];
      expect(day.expectedMinor, held.fold(0, (s, x) => s + x));
    },
  );

  test('payments with no record can become a sale, a customer paying, '
      'or other income', () async {
    final c = container();
    final controller = c.read(salesControllerProvider);
    await controller.sell([
      const SalePart(SalePaymentMethod.credit, 50000),
    ], credit: const CreditTerms(customer: 'Otieno'));
    final a = await tx(mpesa, 35000, 16);
    final b = await tx(mpesa, 20000, 17);
    final d = await tx(mpesa, 30000, 12);
    final today = CalendarDate(2026, 11, 5);
    var open = await controller.unmatchedOn(today);
    expect(open.map((e) => e.id), [b, a, d]);

    await controller.saleFromPayment(open.firstWhere((e) => e.id == a));
    await controller.customerPaidBy(
      open.firstWhere((e) => e.id == b),
      'Otieno',
    );
    await controller.otherIncome(open.firstWhere((e) => e.id == d));
    open = await controller.unmatchedOn(today);
    expect(open, isEmpty);

    final otieno = (await c.read(customersProvider.future)).single;
    expect(otieno.owedMinor, 30000);
    final sales = await c.read(salesTodayProvider.future);
    expect(sales.day.byWay[SalePaymentMethod.mpesa], 35000);
    final other = await (db.select(
      db.transactions,
    )..where((t) => t.id.equals(d))).getSingle();
    final key = (await (db.select(
      db.categories,
    )..where((x) => x.id.equals(other.categoryOverrideId!))).getSingle()).key;
    expect(key, otherBusinessIncomeSeed.key);
  });

  test('a customer who pays more than they owe leaves another customer\'s '
      'debt in the books', () async {
    final c = container();
    final controller = c.read(salesControllerProvider);
    await controller.sell([
      const SalePart(SalePaymentMethod.credit, 50000),
    ], credit: const CreditTerms(customer: 'Otieno'));
    await controller.sell([
      const SalePart(SalePaymentMethod.credit, 30000),
    ], credit: const CreditTerms(customer: 'Wanjiru'));
    final paid = await tx(mpesa, 80000, 15);
    final entry = (await controller.unmatchedOn(CalendarDate(2026, 11, 5)))
        .singleWhere((e) => e.id == paid);
    await controller.customerPaidBy(entry, 'Otieno');

    final owed = {
      for (final x in await c.read(customersProvider.future))
        x.name: x.owedMinor,
    };
    expect(owed, {'Wanjiru': 30000, 'Otieno': 0});
    final books = await c.read(booksProvider.future);
    final period = ReportPeriod.thisMonth(CalendarDate(2026, 11, 5));
    final summary = balanceSummary(books, period, currency: 'KES');
    expect(summary.owedToYouMinor, 30000);
    // The 300 beyond what Otieno owed is income, as change given back
    // would take it off again.
    final pnl = profitAndLoss(
      books,
      period,
      categoryNames: const {},
      currency: 'KES',
    );
    expect(pnl.incomeMinor, 110000);
  });

  test('a customer who owes nothing more leaves another customer\'s debt in '
      'the books', () async {
    final c = container();
    final controller = c.read(salesControllerProvider);
    await controller.sell([
      const SalePart(SalePaymentMethod.credit, 50000),
    ], credit: const CreditTerms(customer: 'Otieno'));
    await controller.sell([
      const SalePart(SalePaymentMethod.credit, 30000),
    ], credit: const CreditTerms(customer: 'Wanjiru'));
    // Otieno pays what he owes, then 300 more; both are filed as him
    // paying what he owes.
    for (final (amount, hour) in [(50000, 15), (30000, 16)]) {
      final paid = await tx(mpesa, amount, hour);
      final entry = (await controller.unmatchedOn(CalendarDate(2026, 11, 5)))
          .singleWhere((e) => e.id == paid);
      await controller.customerPaidBy(entry, 'Otieno');
    }

    final owed = {
      for (final x in await c.read(customersProvider.future))
        x.name: x.owedMinor,
    };
    expect(owed, {'Wanjiru': 30000, 'Otieno': 0});
    final books = await c.read(booksProvider.future);
    final period = ReportPeriod.thisMonth(CalendarDate(2026, 11, 5));
    expect(
      balanceSummary(books, period, currency: 'KES').owedToYouMinor,
      30000,
    );
    // The second payment took nothing off what Otieno owed: it is income.
    final pnl = profitAndLoss(
      books,
      period,
      categoryNames: const {},
      currency: 'KES',
    );
    expect(pnl.incomeMinor, 110000);
    expect(books.unbalanced, isEmpty);
  });

  testAppWidgets('closing books a difference only when asked', (tester) async {
    final c = ProviderContainer(overrides: overrides());
    addTearDown(c.dispose);
    await tester.runAsync(() => tx(cash, 80000, 10));
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CloseDayScreen(),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await settleFrames(tester);
    expect(find.text('1,800'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('close-counted')), '1750');
    await tester.pump();
    expect(find.byKey(const Key('close-gap')), findsOneWidget);
    await tester.tap(find.byKey(const Key('close-book')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('close-day')));
    await settleFrames(tester);

    final close = await tester.runAsync(
      () => c.read(dayClosesRepositoryProvider).on(CalendarDate(2026, 11, 5)),
    );
    expect(close!.differenceMinor, -5000);
    final booked = await tester.runAsync(
      () =>
          (db.select(db.transactions)..where(
                (t) => t.direction.equalsValue(TransactionDirection.outflow),
              ))
              .getSingle(),
    );
    expect(booked!.amountMinor, 5000);
  });
}
