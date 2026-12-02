import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/books/journal_balances.dart';
import 'package:pesaclarity/src/domain/budget/safe_to_spend.dart';
import 'package:pesaclarity/src/domain/budget/until_next_money.dart';
import 'package:pesaclarity/src/domain/income/income_sources.dart';
import 'package:pesaclarity/src/domain/income/make_it_last.dart';
import 'package:pesaclarity/src/domain/income/payday.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/domain/spaces/money_between_spaces.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/accounts/application/my_accounts_providers.dart';
import 'package:pesaclarity/src/features/home/application/cash_flow_forecast_provider.dart';
import 'package:pesaclarity/src/features/home/application/health_index_provider.dart';
import 'package:pesaclarity/src/features/home/application/safe_to_spend_provider.dart';
import 'package:pesaclarity/src/features/home/application/upcoming_bills_provider.dart';
import 'package:pesaclarity/src/features/home/presentation/your_month_section.dart';
import 'package:pesaclarity/src/features/income/application/income_providers.dart';
import 'package:pesaclarity/src/features/review/application/review_providers.dart';
import 'package:pesaclarity/src/features/spaces/application/money_between_spaces_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

void main() {
  group('safeToSpendTodayProvider', () {
    late AppDatabase db;
    late ProviderContainer container;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          // Monday 26 October 2026, 08:00 EAT.
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 10, 26, 5)),
        ],
      );
    });

    tearDown(() async {
      container.dispose();
      await db.close();
    });

    Future<int> category(String name, {required bool daily}) => db
        .into(db.categories)
        .insert(
          CategoriesCompanion.insert(
            name: name,
            type: CategoryType.expense,
            isDailySpending: Value(daily),
          ),
        );

    test('is null without a day-to-day budget', () async {
      expect(await container.read(safeToSpendTodayProvider.future), isNull);
    });

    test('uses monthly budgets and this month\'s one-offs', () async {
      final food = await category('Food', daily: true);
      final rent = await category('Rent', daily: false);
      final account = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );

      Future<void> recurring(int categoryId, int amount, {DateTime? end}) => db
          .into(db.recurring)
          .insert(
            RecurringCompanion.insert(
              name: 'Line $amount',
              categoryId: Value(categoryId),
              amountMinor: amount,
              frequency: RecurrenceFrequency.monthly,
              startDate: DateTime.utc(2026),
              endDate: Value(end),
            ),
          );
      await recurring(food, 2500000);
      await recurring(rent, 4000000);
      await recurring(food, 999900, end: DateTime.utc(2026, 9, 30));
      await db
          .into(db.budgetItems)
          .insert(
            BudgetItemsCompanion.insert(
              month: 202610,
              name: 'Visitors',
              categoryId: Value(food),
              amountMinor: 500000,
              kind: BudgetItemKind.oneOff,
            ),
          );

      await db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: DateTime.utc(2026, 10, 10, 9),
              amountMinor: 2400000,
              direction: TransactionDirection.outflow,
              categoryOverrideId: Value(food),
              source: TransactionSource.manual,
            ),
          );

      // Listened, as Home does, so a change to the ledger while it works
      // rebuilds it instead of pausing it.
      container.listen(safeToSpendTodayProvider, (_, _) {});
      final result = await container.read(safeToSpendTodayProvider.future);
      expect(result, isNotNull);
      expect(result!.today, CalendarDate(2026, 10, 26));
      expect(result.budgetMinor, 3000000);
      expect(result.spentBeforeTodayMinor, 2400000);
      expect(result.weekdayLimitMinor, 100000);
    });

    test('follows the pay cycle, budget prorated, with a payday', () async {
      final food = await category('Food', daily: true);
      final account = await db
          .into(db.accounts)
          .insert(
            AccountsCompanion.insert(
              name: 'M-Pesa',
              type: AccountType.mpesa,
              openingDate: DateTime.utc(2026),
            ),
          );
      await db
          .into(db.recurring)
          .insert(
            RecurringCompanion.insert(
              name: 'Food',
              categoryId: Value(food),
              amountMinor: 3100000,
              frequency: RecurrenceFrequency.monthly,
              startDate: DateTime.utc(2026),
            ),
          );
      Future<void> spend(DateTime at, int amount) => db
          .into(db.transactions)
          .insert(
            TransactionsCompanion.insert(
              accountId: account,
              occurredAt: at,
              amountMinor: amount,
              direction: TransactionDirection.outflow,
              categoryOverrideId: Value(food),
              source: TransactionSource.manual,
            ),
          );
      await spend(DateTime.utc(2026, 10, 10, 9), 2000000); // before payday
      await spend(DateTime.utc(2026, 10, 20, 9), 300000);

      final paid = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 10, 26, 5)),
          // Paid fortnightly, last on Thursday 15 October.
          paydayProvider.overrideWith(
            (ref) async =>
                Payday(last: CalendarDate(2026, 10, 15), gapDays: 14),
          ),
        ],
      );
      addTearDown(paid.dispose);
      paid.listen(safeToSpendTodayProvider, (_, _) {});
      final result = (await paid.read(safeToSpendTodayProvider.future))!;
      expect(result.payCycle, isTrue);
      expect(result.periodFirst, CalendarDate(2026, 10, 15));
      expect(result.periodLast, CalendarDate(2026, 10, 28));
      // 14 of the 31 days from 15 Oct to 15 Nov.
      expect(result.budgetMinor, 1400000);
      expect(result.spentBeforeTodayMinor, 300000);
      // Monday 26 to Wednesday 28: three weekdays.
      expect(result.weekdaysLeft, 3);
      expect(result.weekendDaysLeft, 0);
      expect(result.weekdayLimitMinor, 1100000 ~/ 3);
    });
  });

  testWidgets('Your month shows what is left, not safe to spend', (
    tester,
  ) async {
    final result = SafeToSpend(
      today: CalendarDate(2026, 10, 26),
      budgetMinor: 3000000,
      spentBeforeTodayMinor: 2400000,
      spentTodayMinor: 40000,
      weekdaysLeft: 5,
      weekendDaysLeft: 1,
      weekdayLimitMinor: 100000,
      weekendLimitMinor: 100000,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          readsMpesaHereProvider.overrideWithValue(const AsyncData(false)),
          pendingReviewProvider.overrideWith((ref) => Stream.value(const [])),
          safeToSpendTodayProvider.overrideWith((ref) async => result),
          cashFlowForecastProvider.overrideWith((ref) async => null),
          healthIndexProvider.overrideWith((ref) async => null),
          upcomingBillsProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(child: YourMonthSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Safe to spend today is Home's; Your month keeps what is left.
    expect(find.text('Safe to spend today · Weekday'), findsNothing);
    expect(find.text('5,600'), findsOneWidget);
  });

  testWidgets('before there is anything to count, Your month says when', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          readsMpesaHereProvider.overrideWithValue(const AsyncData(false)),
          pendingReviewProvider.overrideWith((ref) => Stream.value(const [])),
          safeToSpendTodayProvider.overrideWith((ref) async => null),
          untilNextMoneyProvider.overrideWith((ref) async => null),
          cashFlowForecastProvider.overrideWith((ref) async => null),
          healthIndexProvider.overrideWith((ref) async => null),
          upcomingBillsProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(child: YourMonthSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Safe to spend today'), findsNothing);
    expect(find.text('Soon'), findsNWidgets(2));
    expect(
      find.text('Shows once Plan has a day-to-day budget'),
      findsOneWidget,
    );
    // Not a dead end: a way to Plan.
    expect(find.byKey(const Key('month-open-plan')), findsOneWidget);
    expect(find.text('Shows after two weeks of records'), findsOneWidget);
    expect(find.textContaining('—'), findsNothing);
    expect(find.textContaining('KES'), findsNothing);
  });

  testWidgets('Your month shows On hand for a student', (tester) async {
    final until = UntilNextMoney.calculate(
      today: CalendarDate(2026, 11, 14),
      basis: NextMoneyBasis.rhythm,
      onHandAtStartMinor: 500000,
      billsMinor: 150000,
      spentTodayMinor: 0,
      paceMinor: 40000,
      usualTodayMinor: 40000,
      historyDays: 60,
      nextMoney: CalendarDate(2026, 11, 24),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          readsMpesaHereProvider.overrideWithValue(const AsyncData(false)),
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 14, 6)),
          pendingReviewProvider.overrideWith((ref) => Stream.value(const [])),
          safeToSpendTodayProvider.overrideWith((ref) async => null),
          untilNextMoneyProvider.overrideWith((ref) async => until),
          // Nothing of On hand is another space's (decision 0027).
          moneyBetweenSpacesProvider.overrideWith(
            (ref) async =>
                MoneyBetweenSpaces.of(const [], JournalBalances(const [])),
          ),
          latestArrivalProvider.overrideWith(
            (ref) async => LedgerEntry(
              id: 3,
              accountId: 1,
              occurredAt: DateTime.utc(2026, 11, 13, 9),
              amountMinor: 500000,
              direction: TransactionDirection.inflow,
              kind: TransactionKind.received,
              payeeName: 'Test Mum',
            ),
          ),
          makeItLastProvider.overrideWith(_NoPin.new),
          purposeQueueProvider.overrideWith(
            (ref) async => [
              LedgerEntry(
                id: 8,
                accountId: 1,
                occurredAt: DateTime.utc(2026, 11, 13, 9),
                amountMinor: 300000,
                direction: TransactionDirection.inflow,
                kind: TransactionKind.received,
                payeeName: 'Test Wanjiku',
                needsPurpose: true,
              ),
            ],
          ),
          incomeSourcesProvider.overrideWith(
            () => _FixedSources({IncomeSource.support}),
          ),
          cashFlowForecastProvider.overrideWith((ref) async => null),
          healthIndexProvider.overrideWith((ref) async => null),
          upcomingBillsProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(
            body: SingleChildScrollView(child: YourMonthSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Safe to spend until the next money is Home's.
    expect(find.byKey(const Key('until-next-money')), findsNothing);
    // On hand also has its own tile, beside the runway.
    expect(
      find.descendant(
        of: find.byKey(const Key('home-on-hand')),
        matching: find.text('5,000'),
      ),
      findsOneWidget,
    );
    // Not enough history for a pace yet.
    expect(find.text('Shows after two weeks of records'), findsOneWidget);
    expect(find.text('—'), findsNothing);
    expect(find.textContaining('KES'), findsNothing);
  });
}

class _FixedSources extends IncomeSourcesController {
  _FixedSources(this.picked);

  final Set<IncomeSource> picked;

  @override
  Future<IncomeSources> build() async => IncomeSources(picked);
}

class _NoPin extends MakeItLastController {
  @override
  Future<MakeItLastPin?> build() async => null;
}
