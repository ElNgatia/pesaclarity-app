import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/categories_repository.dart';
import 'package:pesaclarity/src/data/repositories/plan_repository.dart';
import 'package:pesaclarity/src/data/repositories/transactions_repository.dart';
import 'package:pesaclarity/src/domain/plan/month_plan.dart';
import 'package:pesaclarity/src/domain/plan/plan_inputs.dart' as inputs;
import 'package:pesaclarity/src/domain/plan/upcoming_bills.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/home/application/upcoming_bills_provider.dart';
import 'package:pesaclarity/src/features/plan/application/month_close.dart';
import 'package:pesaclarity/src/features/plan/application/plan_providers.dart';

import '../../helpers/test_app.dart';

// Made-up money: rent of KES 20,000 to EXAMPLE LANDLORD, due on the 30th,
// and an M-Pesa line. A month is frozen the first time Plan is read after
// it ends, and its unpaid bills go to the next month as arrears. Money can
// still reach the closed month after that.

final _october = YearMonth(2026, 10);
final _november = YearMonth(2026, 11);
final _december = YearMonth(2026, 12);

/// Wednesday 2 December 2026, 08:00 EAT: the app is opened for the first
/// time since 27 November.
final _opened = DateTime.utc(2026, 12, 2, 5);

void main() {
  late AppDatabase db;
  late DriftPlanRepository plan;
  late DriftTransactionsRepository transactions;
  late int account;
  late int rent;

  setUp(() async {
    db = openTestDatabase();
    plan = DriftPlanRepository(db);
    transactions = DriftTransactionsRepository(db);
    account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026),
          ),
        );
    rent = await db
        .into(db.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'Example rent',
            type: CategoryType.expense,
          ),
        );
  });

  Future<int> rentFrom(CalendarDate start, {int amountMinor = 2000000}) =>
      plan.saveRecurring(
        name: 'Rent',
        categoryId: rent,
        amountMinor: amountMinor,
        frequency: RecurrenceFrequency.monthly,
        startDate: start,
      );

  Future<int> pay(
    DateTime at,
    int minor, {
    int? category,
    TransactionSource source = TransactionSource.sms,
  }) => transactions.add(
    TransactionsCompanion.insert(
      accountId: account,
      occurredAt: at,
      amountMinor: minor,
      direction: TransactionDirection.outflow,
      kind: const Value(TransactionKind.paybill),
      source: source,
      counterpartyName: const Value('EXAMPLE LANDLORD'),
      categoryOverrideId: Value(category),
    ),
  );

  Future<void> freeze(DateTime now) async => closeFinishedMonths(
    plan: plan,
    transactions: transactions,
    firstMonth: (await plan.firstPlanMonth())!,
    now: now,
  );

  Future<bool> settle() =>
      settleCarriedArrears(plan: plan, transactions: transactions);

  /// The lines of [month]'s plan: name, amount and where each came from.
  Future<List<(String, int, PlanLineSource)>> lines(YearMonth month) async => [
    for (final l in (await plan.monthPlan(month)).lines)
      (l.name, l.amountMinor, l.source),
  ];

  const decemberRent = ('Rent', 2000000, PlanLineSource.recurring);
  const arrear = ('Rent', 2000000, PlanLineSource.arrears);

  group('through Plan, as the app reads it', () {
    late ProviderContainer container;

    setUp(() {
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => _opened),
        ],
      );
      addTearDown(container.dispose);
    });

    test('rent paid on the 29th, its message read after the month was '
        'frozen: no arrear is left in December', () async {
      await rentFrom(CalendarDate(2026, 11, 30));
      // Home reads Plan as the app opens, which freezes November.
      container.listen(planViewProvider(_december), (_, _) {});
      container.listen(upcomingBillsProvider, (_, _) {});
      var view = await container.read(planViewProvider(_december).future);
      expect(await plan.lastFrozenMonth(), _november);
      expect(
        [for (final l in view.plan.lines) l.source],
        [PlanLineSource.recurring, PlanLineSource.arrears],
      );

      // The scan started by the same app open now reads the message for
      // the rent paid on Sunday 29 November.
      await pay(DateTime.utc(2026, 11, 29, 9), 2000000, category: rent);
      // Lets the database's change notices reach the providers.
      await pumpEventQueue();

      view = await container.read(planViewProvider(_december).future);
      expect(
        [for (final l in view.plan.lines) (l.name, l.amountMinor, l.source)],
        [decemberRent],
      );
      // Home's Coming up owes December's rent only.
      final coming = await container.read(upcomingBillsProvider.future);
      expect([for (final b in coming) (b.name, b.amountMinor)], <Object>[]);
      final owed = upcomingBills(
        thisMonth: await plan.monthPlan(_december),
        entries: await transactions.ledgerEntries(
          from: _december.startInstant,
          to: _december.endInstant,
        ),
        today: CalendarDate(2026, 12, 2),
        horizonDays: 31,
      );
      expect(
        [for (final b in owed) (b.name, b.amountMinor)],
        [('Rent', 2000000)],
      );
      // November stays frozen as it was.
      final frozen = (await plan.snapshot(_november))!;
      expect(frozen.categories.single.actualMinor, 0);
    });

    test('rent that was not paid stays as an arrear', () async {
      await rentFrom(CalendarDate(2026, 11, 30));
      container.listen(planViewProvider(_december), (_, _) {});
      await container.read(planViewProvider(_december).future);

      // Other money moves; nothing pays November's rent.
      await pay(DateTime.utc(2026, 11, 29, 9), 150000);
      await pay(DateTime.utc(2026, 12, 1, 9), 2000000, category: rent);
      await pumpEventQueue();

      final view = await container.read(planViewProvider(_december).future);
      expect(
        {for (final l in view.plan.lines) (l.name, l.amountMinor, l.source)},
        {decemberRent, arrear},
      );
    });

    test('an arrear already left in December goes the next time Plan '
        'loads', () async {
      // November was frozen before its rent's message was read, and the
      // message is in by now.
      await rentFrom(CalendarDate(2026, 11, 30));
      await freeze(DateTime.utc(2026, 12, 1, 6));
      await pay(DateTime.utc(2026, 11, 29, 9), 2000000, category: rent);
      expect(await lines(_december), [decemberRent, arrear]);

      final view = await container.read(planViewProvider(_december).future);
      expect(
        [for (final l in view.plan.lines) (l.name, l.amountMinor, l.source)],
        [decemberRent],
      );
    });
  });

  group('after November is frozen on 2 December', () {
    setUp(() async {
      await rentFrom(CalendarDate(2026, 11, 30));
      await freeze(_opened);
      expect(await lines(_december), [decemberRent, arrear]);
    });

    test('nothing changes while nothing reaches November', () async {
      expect(await settle(), isFalse);
      expect(await lines(_december), [decemberRent, arrear]);
    });

    test('a statement imported later takes the arrear away', () async {
      // Thursday 3 December: a statement with the rent paid on 29 November.
      await pay(
        DateTime.utc(2026, 11, 29, 9),
        2000000,
        category: rent,
        source: TransactionSource.statement,
      );
      expect(await settle(), isTrue);
      expect(await lines(_december), [decemberRent]);
      // Once is enough.
      expect(await settle(), isFalse);
    });

    test('a payment given its category later takes the arrear away', () async {
      final payment = await pay(DateTime.utc(2026, 11, 29, 9), 2000000);
      expect(await settle(), isFalse);
      expect(await lines(_december), [decemberRent, arrear]);

      await DriftCategoriesRepository(db).setOverride(payment, rent);
      expect(await settle(), isTrue);
      expect(await lines(_december), [decemberRent]);
    });

    test('part of the rent paid lowers the arrear to what is left', () async {
      await pay(DateTime.utc(2026, 11, 29, 9), 1200000, category: rent);
      expect(await settle(), isTrue);
      expect(await lines(_december), [
        decemberRent,
        ('Rent', 800000, PlanLineSource.arrears),
      ]);
    });

    test('rent paid in December is not November\'s', () async {
      await pay(DateTime.utc(2026, 12, 1, 9), 2000000, category: rent);
      expect(await settle(), isFalse);
      expect(await lines(_december), [decemberRent, arrear]);
    });

    test('an arrear comes back up to what was frozen, never above', () async {
      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        1200000,
        category: rent,
      );
      await settle();
      expect(await lines(_december), [
        decemberRent,
        ('Rent', 800000, PlanLineSource.arrears),
      ]);
      // The payment turns out not to be rent after all.
      await DriftCategoriesRepository(db).setOverride(payment, null);
      expect(await settle(), isTrue);
      expect(await lines(_december), [decemberRent, arrear]);
      // Money leaving November that the freeze counted adds nothing above.
      expect(await settle(), isFalse);
      expect(await lines(_december), [decemberRent, arrear]);
    });

    test('an arrear taken out comes back when its payment was for something '
        'else', () async {
      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        2000000,
        category: rent,
      );
      expect(await settle(), isTrue);
      expect(await lines(_december), [decemberRent]);
      expect(await plan.monthsWithCarriedArrears(), isEmpty);

      await DriftCategoriesRepository(db).setOverride(payment, null);
      expect(await settle(), isTrue);
      expect(await lines(_december), [decemberRent, arrear]);
      expect(await settle(), isFalse);
    });

    test('an arrear the person deleted stays deleted', () async {
      final carried = (await plan.snapshot(_november))!.carriedArrears.single;
      // Seen once, as frozen.
      expect(await settle(), isFalse);
      await plan.deleteBudgetItem(carried.id!);
      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        2000000,
        category: rent,
      );
      await settle();
      await DriftCategoriesRepository(db).setOverride(payment, null);
      await settle();
      expect(await lines(_december), [decemberRent]);
    });

    test('an amount the person gave an arrear is its new cap', () async {
      final carried = (await plan.snapshot(_november))!.carriedArrears.single;
      expect(await settle(), isFalse);
      await plan.saveBudgetItem(
        inputs.BudgetItem(
          id: carried.id,
          month: carried.month,
          name: carried.name,
          categoryId: carried.categoryId,
          amountMinor: 500000,
          kind: carried.kind,
        ),
      );
      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        1800000,
        category: rent,
      );
      expect(await settle(), isTrue);
      expect(await lines(_december), [
        decemberRent,
        ('Rent', 200000, PlanLineSource.arrears),
      ]);
      await DriftCategoriesRepository(db).setOverride(payment, null);
      expect(await settle(), isTrue);
      expect(await lines(_december), [
        decemberRent,
        ('Rent', 500000, PlanLineSource.arrears),
      ]);
    });

    test('an arrear the person changed is left alone', () async {
      final carried = (await plan.snapshot(_november))!.carriedArrears.single;
      await plan.saveBudgetItem(
        inputs.BudgetItem(
          id: carried.id,
          month: carried.month,
          name: 'Rent owed to the landlord',
          categoryId: carried.categoryId,
          amountMinor: 500000,
          kind: carried.kind,
        ),
      );
      await pay(DateTime.utc(2026, 11, 29, 9), 2000000, category: rent);
      expect(await settle(), isFalse);
      expect(await lines(_december), [
        decemberRent,
        ('Rent owed to the landlord', 500000, PlanLineSource.arrears),
      ]);
    });

    test('lowering the rent later does not lower what November owed', () async {
      final bill = (await plan.monthPlan(_december)).lines
          .firstWhere((l) => l.source == PlanLineSource.recurring)
          .sourceId!;
      await plan.saveRecurring(
        id: bill,
        name: 'Rent',
        categoryId: rent,
        amountMinor: 1800000,
        frequency: RecurrenceFrequency.monthly,
        startDate: CalendarDate(2026, 11, 30),
      );
      expect(await settle(), isFalse);
      expect(await lines(_december), [
        ('Rent', 1800000, PlanLineSource.recurring),
        arrear,
      ]);
    });
  });

  test('two months closed at once: paying the first clears what the second '
      'carried too', () async {
    await rentFrom(CalendarDate(2026, 10, 30));
    // November's rent was paid on time; October's message was never read.
    await pay(DateTime.utc(2026, 11, 30, 9), 2000000, category: rent);
    await freeze(_opened);
    // October's arrear took November's payment, so November's own rent was
    // carried into December.
    expect(
      (await lines(_november)).where((l) => l.$3 == PlanLineSource.arrears),
      [arrear],
    );
    expect(await lines(_december), [decemberRent, arrear]);

    // A statement brings October's rent, paid on the 29th.
    await pay(
      DateTime.utc(2026, 10, 29, 9),
      2000000,
      category: rent,
      source: TransactionSource.statement,
    );
    expect(await settle(), isTrue);
    expect(await lines(_november), [
      ('Rent', 2000000, PlanLineSource.recurring),
    ]);
    expect(await lines(_december), [decemberRent]);
    expect(await plan.monthsWithCarriedArrears(), isEmpty);
    // Both months stay frozen as they were.
    expect((await plan.snapshot(_october))!.categories.single.actualMinor, 0);
    expect(
      (await plan.snapshot(_november))!.categories.single.plannedMinor,
      4000000,
    );
  });

  group('a payment that moves between bills', () {
    late int water;

    /// The arrears in December's plan, by name.
    Future<List<(String, int)>> arrears() async => [
      for (final l in await lines(_december))
        if (l.$3 == PlanLineSource.arrears) (l.$1, l.$2),
    ];

    setUp(() async {
      await rentFrom(CalendarDate(2026, 11, 30));
      water = await db
          .into(db.categories)
          .insert(
            CategoriesCompanion.insert(
              name: 'Example water',
              type: CategoryType.expense,
            ),
          );
    });

    Future<void> bill(String name, int? category, int minor) =>
        plan.saveRecurring(
          name: name,
          categoryId: category,
          amountMinor: minor,
          frequency: RecurrenceFrequency.monthly,
          startDate: CalendarDate(2026, 11, 30),
        );

    test('read uncategorised, then sorted as rent: water keeps its '
        'arrear', () async {
      // A bill with no category, never paid.
      await bill('Water', null, 200000);
      await freeze(_opened);
      expect(
        await arrears(),
        unorderedEquals([('Rent', 2000000), ('Water', 200000)]),
      );

      // The scan stores the rent paid on 29 November, not sorted yet.
      final payment = await pay(DateTime.utc(2026, 11, 29, 9), 2000000);
      await settle();
      expect(await arrears(), [('Rent', 2000000)]);

      // Then it is sorted as rent.
      await DriftCategoriesRepository(db).setOverride(payment, rent);
      expect(await settle(), isTrue);
      expect(await arrears(), [('Water', 200000)]);
      expect(await settle(), isFalse);
    });

    test('moved from one bill to another, the arrears follow it', () async {
      await bill('Water', water, 2000000);
      await freeze(_opened);
      expect(
        await arrears(),
        unorderedEquals([('Rent', 2000000), ('Water', 2000000)]),
      );

      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        2000000,
        category: water,
      );
      await settle();
      expect(await arrears(), [('Rent', 2000000)]);

      // It was the rent.
      await DriftCategoriesRepository(db).setOverride(payment, rent);
      await settle();
      expect(await arrears(), [('Water', 2000000)]);
    });

    test('sorted wrongly, then put right', () async {
      await bill('Water', water, 200000);
      await freeze(_opened);

      final payment = await pay(
        DateTime.utc(2026, 11, 29, 9),
        200000,
        category: rent,
      );
      await settle();
      expect(
        await arrears(),
        unorderedEquals([('Rent', 1800000), ('Water', 200000)]),
      );

      await DriftCategoriesRepository(db).setOverride(payment, water);
      await settle();
      expect(await arrears(), [('Rent', 2000000)]);
    });
  });

  test('a month that carried nothing on ends the look back', () async {
    await rentFrom(CalendarDate(2026, 10, 30));
    // November paid its own rent and October's arrear.
    await pay(DateTime.utc(2026, 11, 30, 9), 4000000, category: rent);
    await freeze(_opened);
    expect(await lines(_december), [decemberRent]);

    // October's rent turns up later. It is in no plan that is still owed.
    await pay(
      DateTime.utc(2026, 10, 29, 9),
      2000000,
      category: rent,
      source: TransactionSource.statement,
    );
    expect(await settle(), isFalse);
    expect(await lines(_december), [decemberRent]);
  });
}
