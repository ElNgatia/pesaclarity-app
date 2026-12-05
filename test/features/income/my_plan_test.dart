import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/budget/my_plan.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/home/application/cash_flow_forecast_provider.dart';
import 'package:pesaclarity/src/features/income/application/income_providers.dart';
import 'package:pesaclarity/src/features/income/application/my_plan_providers.dart';

// Made-up money: an M-Pesa line with KES 3,000 of food a day and a salary
// on the 25th.

void main() {
  late AppDatabase db;
  late int mpesa;
  late int food;

  // Wednesday 2 December 2026, 08:00 EAT.
  final now = DateTime.utc(2026, 12, 2, 5);
  final today = CalendarDate.local(now);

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
    mpesa = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'M-Pesa',
            type: AccountType.mpesa,
            openingDate: DateTime.utc(2026, 7, 31, 21),
            openingBalanceMinor: const Value(40000000),
          ),
        );
    final salary = (await (db.select(
      db.categories,
    )..where((c) => c.key.equals('salary'))).getSingle()).id;
    for (final month in [8, 9, 10, 11]) {
      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: mpesa,
              occurredAt: DateTime.utc(2026, month, 25, 6),
              amountMinor: 5000000,
              direction: TransactionDirection.inflow,
              kind: const Value(TransactionKind.received),
              counterpartyName: const Value('EXAMPLE EMPLOYER LTD'),
              counterpartyKind: const Value(PayeeIdentifierKind.phone),
              counterpartyValue: const Value('0700000001'),
              categoryOverrideId: Value(salary),
              source: TransactionSource.sms,
            ),
          );
    }
    await db.batch((b) {
      for (
        var d = CalendarDate(2026, 8, 1);
        d.isBefore(today);
        d = d.addDays(1)
      ) {
        b.insert(
          db.transactions,
          TransactionsCompanion.insert(
            accountId: mpesa,
            occurredAt: d.startInstant.add(const Duration(hours: 12)),
            amountMinor: 300000,
            direction: TransactionDirection.outflow,
            kind: const Value(TransactionKind.till),
            categoryOverrideId: Value(food),
            source: TransactionSource.sms,
          ),
        );
      }
    });
  });

  tearDown(() => db.close());

  ProviderContainer container() {
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> save(ProviderContainer c, MyPlanSettings settings) =>
      c.read(myPlanProvider.notifier).save(settings);

  test('the defaults, saved or not, give the same plan', () async {
    final c = container();
    final before = (await c.read(untilNextMoneyProvider.future))!;
    final forecastBefore = (await c.read(cashFlowForecastProvider.future))!;
    await save(c, const MyPlanSettings());
    final after = (await c.read(untilNextMoneyProvider.future))!;
    expect(after.days, before.days);
    expect(after.dailyMinor, before.dailyMinor);
    expect(after.lastsUntil, before.lastsUntil);
    expect(after.protectedMinor, 0);
    final forecast = (await c.read(cashFlowForecastProvider.future))!;
    expect(forecast.runwayDays, forecastBefore.runwayDays);
    expect(forecast.pace.weekdayMinor, 300000);
  });

  test('a picked day ends the plan; one past is ignored', () async {
    final c = container();
    final before = (await c.read(untilNextMoneyProvider.future))!;
    await save(
      c,
      MyPlanSettings(
        end: PlanEnd.pickedDate,
        endDate: CalendarDate(2026, 12, 11),
      ),
    );
    final picked = (await c.read(untilNextMoneyProvider.future))!;
    expect(picked.days, 10);
    expect(picked.lastDay, CalendarDate(2026, 12, 11));

    await save(
      c,
      MyPlanSettings(
        end: PlanEnd.pickedDate,
        endDate: CalendarDate(2026, 11, 30),
      ),
    );
    final past = (await c.read(untilNextMoneyProvider.future))!;
    expect(past.days, before.days);
    expect(past.dailyMinor, before.dailyMinor);
  });

  test(
    'an own pace replaces the learnt one in the plan and the forecast',
    () async {
      final c = container();
      await save(
        c,
        const MyPlanSettings(pace: PaceSource.own, ownPaceMinor: 100000),
      );
      final plan = (await c.read(untilNextMoneyProvider.future))!;
      final forecast = (await c.read(cashFlowForecastProvider.future))!;
      expect(forecast.pace.weekdayMinor, 100000);
      expect(forecast.pace.weekendMinor, 100000);
      // The money lasts three times as long at a third of the pace.
      expect(
        today.daysUntil(plan.lastsUntil!),
        (plan.onHandMinor - plan.billsMinor) ~/ 100000,
      );
    },
  );

  test('a protected category comes off before the daily amount', () async {
    final c = container();
    final before = (await c.read(untilNextMoneyProvider.future))!;
    await save(c, MyPlanSettings(protectedCategoryIds: {food}));
    final after = (await c.read(untilNextMoneyProvider.future))!;
    // KES 3,000 a day of food over the plan's days.
    expect(after.protectedMinor, 300000 * after.days);
    // The usual day still caps the daily amount: the protected money comes
    // out of what was spare.
    expect(after.dailyMinor, before.dailyMinor);
    expect(after.spareMinor, before.spareMinor - after.protectedMinor);
    final view = (await c.read(myPlanViewProvider.future))!;
    expect(view.usualDaily[food], 300000);
    expect(view.learntPace.weekdayMinor, 300000);
    expect(view.moneyComesIn.source, MoneyComesInSource.rhythm);
    expect(view.moneyComesIn.next, CalendarDate(2026, 12, 26));
  });
}
