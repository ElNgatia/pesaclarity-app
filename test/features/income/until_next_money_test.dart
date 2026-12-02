import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/daily_amounts_repository.dart';
import 'package:pesaclarity/src/data/repositories/plan_repository.dart';
import 'package:pesaclarity/src/domain/budget/until_next_money.dart';
import 'package:pesaclarity/src/domain/income/income_sources.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/home/application/upcoming_bills_provider.dart';
import 'package:pesaclarity/src/features/income/application/income_providers.dart';

// Made-up money: an M-Pesa line, a salary from EXAMPLE EMPLOYER LTD, odd
// money from a friend, rent and food.

void main() {
  late AppDatabase db;
  late int mpesa;
  late int food;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    food = await db
        .into(db.categories)
        .insert(
          CategoriesCompanion.insert(
            name: 'Example food',
            type: CategoryType.expense,
            isDailySpending: const Value(true),
          ),
        );
  });

  tearDown(() => db.close());

  Future<void> open(DateTime on, int balanceMinor) async {
    mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: on,
            openingBalanceMinor: Value(balanceMinor),
          ),
        );
  }

  Future<void> add(
    DateTime at,
    int minor, {
    bool inflow = false,
    String? from,
    String? phone,
    int? category,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: mpesa,
          occurredAt: at,
          amountMinor: minor,
          direction: inflow
              ? TransactionDirection.inflow
              : TransactionDirection.outflow,
          kind: Value(inflow ? TransactionKind.received : TransactionKind.till),
          counterpartyName: Value(from),
          counterpartyKind: Value(
            phone == null ? null : PayeeIdentifierKind.phone,
          ),
          counterpartyValue: Value(phone),
          categoryOverrideId: Value(category),
          source: TransactionSource.sms,
        ),
      );

  /// [minor] of food at midday on every day from [first] to the day before
  /// [end].
  Future<void> foodEachDay(CalendarDate first, CalendarDate end, int minor) =>
      db.batch((b) {
        for (var d = first; d.isBefore(end); d = d.addDays(1)) {
          b.insert(
            db.transactions,
            TransactionsCompanion.insert(
              accountId: mpesa,
              occurredAt: d.startInstant.add(const Duration(hours: 12)),
              amountMinor: minor,
              direction: TransactionDirection.outflow,
              kind: const Value(TransactionKind.till),
              categoryOverrideId: Value(food),
              source: TransactionSource.sms,
            ),
          );
        }
      });

  ProviderContainer containerAt(DateTime now) {
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('a salary on the 25th and odd money from a friend', () {
    // Friday 27 November 2026, 08:00 EAT.
    final now = DateTime.utc(2026, 11, 27, 5);

    setUp(() async {
      // Opened on 1 August with KES 184,000.
      await open(DateTime.utc(2026, 7, 31, 21), 18400000);
      final salary = (await (db.select(
        db.categories,
      )..where((c) => c.key.equals('salary'))).getSingle()).id;
      // KES 50,000 on the 25th of August to November.
      for (final month in [8, 9, 10, 11]) {
        await add(
          DateTime.utc(2026, month, 25, 6),
          5000000,
          inflow: true,
          from: 'EXAMPLE EMPLOYER LTD',
          phone: '0700000001',
          category: salary,
        );
      }
      // KES 2,000 from a friend on five odd days.
      for (final (month, day) in [
        (9, 3),
        (9, 19),
        (10, 8),
        (11, 2),
        (11, 14),
      ]) {
        await add(
          DateTime.utc(2026, month, day, 9),
          200000,
          inflow: true,
          from: 'EXAMPLE FRIEND',
          phone: '0700000002',
        );
      }
      // KES 3,000 of food a day to 26 November leaves KES 40,000.
      await foodEachDay(
        CalendarDate(2026, 8, 1),
        CalendarDate(2026, 11, 27),
        300000,
      );
    });

    for (final sources in [
      <IncomeSource>{},
      {IncomeSource.salary},
      {IncomeSource.salary, IncomeSource.support},
    ]) {
      test('the daily amount lasts to payday, sources '
          '${[for (final s in sources) s.name]}', () async {
        final container = containerAt(now);
        if (sources.isNotEmpty) {
          await container.read(incomeSourcesProvider.notifier).choose(sources);
        }
        // The friend's money leaves no rhythm in all arrivals together.
        final pattern = await container.read(incomePatternProvider.future);
        expect(pattern.steady, isFalse);

        final plan = (await container.read(untilNextMoneyProvider.future))!;
        expect(plan.onHandMinor, 4000000);
        expect(plan.basis, NextMoneyBasis.rhythm);
        // 25 November and the usual 31 days.
        expect(plan.nextMoney, CalendarDate(2026, 12, 26));
        expect(plan.days, 29);
        // (40,000 less a tenth) over 29 days, not KES 3,000 for a week.
        expect(plan.dailyMinor, 3600000 ~/ 29);
        // The usual KES 3,000 a day would use it up on 10 December.
        expect(plan.lastsUntil, CalendarDate(2026, 12, 10));
        expect(plan.runsOutEarly, isTrue);
      });
    }

    test("keeps the day's daily amount, the last value winning, and "
        'nothing for the days before', () async {
      final container = containerAt(now);
      final plan = (await container.read(untilNextMoneyProvider.future))!;
      final today = CalendarDate.local(now);
      final kept = await container
          .read(dailyAmountsRepositoryProvider)
          .between(today.addDays(-60), today.addDays(1));
      expect(kept, {today: plan.dailyMinor});

      // A later working-out the same day replaces the row.
      await container
          .read(dailyAmountsRepositoryProvider)
          .record(today, plan.dailyMinor + 100);
      container.invalidate(untilNextMoneyProvider);
      await container.read(untilNextMoneyProvider.future);
      expect(await db.select(db.dailyAmounts).get(), hasLength(1));
      expect(
        (await db.select(db.dailyAmounts).getSingle()).dailyMinor,
        plan.dailyMinor,
      );
    });

    test('business or gigs still plan a week at a time', () async {
      final container = containerAt(now);
      await container.read(incomeSourcesProvider.notifier).choose({
        IncomeSource.salary,
        IncomeSource.business,
      });
      final plan = (await container.read(untilNextMoneyProvider.future))!;
      expect(plan.basis, NextMoneyBasis.rolling);
      expect(plan.days, rollingPlanDays);
    });
  });

  group('rent due on the 1st of next month', () {
    setUp(() async {
      final rent = await db
          .into(db.categories)
          .insert(
            CategoriesCompanion.insert(
              name: 'Example rent',
              type: CategoryType.expense,
            ),
          );
      // Opened on 1 September with KES 100,000.
      await open(DateTime.utc(2026, 8, 31, 21), 10000000);
      // Rent of KES 15,000 on the 1st of every month, from 1 October.
      await DriftPlanRepository(db).saveRecurring(
        name: 'Rent',
        categoryId: rent,
        amountMinor: 1500000,
        frequency: RecurrenceFrequency.monthly,
        startDate: CalendarDate(2026, 10, 1),
      );
      // October's and November's rent, paid on the 1st.
      await add(DateTime.utc(2026, 10, 1, 7), 1500000, category: rent);
      await add(DateTime.utc(2026, 11, 1, 7), 1500000, category: rent);
      // KES 1,000 of food a day to 26 November, and KES 35,000 from a
      // customer, leave KES 18,000.
      await foodEachDay(
        CalendarDate(2026, 9, 1),
        CalendarDate(2026, 11, 27),
        100000,
      );
      await add(
        DateTime.utc(2026, 11, 20, 9),
        3500000,
        inflow: true,
        from: 'EXAMPLE CUSTOMER',
      );
    });

    test('is set aside when it falls inside the days planned', () async {
      // Friday 27 November 2026, 08:00 EAT: rent is due in four days.
      final container = containerAt(DateTime.utc(2026, 11, 27, 5));
      await container.read(incomeSourcesProvider.notifier).choose({
        IncomeSource.business,
      });
      final plan = (await container.read(untilNextMoneyProvider.future))!;
      expect(plan.onHandMinor, 1800000);
      expect(plan.days, rollingPlanDays);
      expect(plan.billsMinor, 1500000);
      expect(plan.bills.single.name, 'Rent');
      expect(plan.bills.single.due, CalendarDate(2026, 12, 1));
      // (18,000 less a tenth and the rent) over 7 days, not KES 1,000.
      expect(plan.dailyMinor, 120000 ~/ 7);

      // The same bill Home lists under Coming up.
      final coming = await container.read(upcomingBillsProvider.future);
      expect(coming.single.dueDate, CalendarDate(2026, 12, 1));
      expect(coming.single.amountMinor, plan.billsMinor);
    });

    test('is left out when it falls after the days planned', () async {
      // Monday 23 November 2026, 08:00 EAT: the week ends on the 29th.
      final container = containerAt(DateTime.utc(2026, 11, 23, 5));
      await container.read(incomeSourcesProvider.notifier).choose({
        IncomeSource.business,
      });
      final plan = (await container.read(untilNextMoneyProvider.future))!;
      expect(plan.lastDay, CalendarDate(2026, 11, 29));
      expect(plan.billsMinor, 0);
      expect(plan.bills, isEmpty);
    });
  });
}
