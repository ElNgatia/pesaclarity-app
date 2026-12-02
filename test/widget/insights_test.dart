import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/health/health_index.dart';
import 'package:pesaclarity/src/domain/health/health_inputs.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/activity/application/activity_providers.dart';
import 'package:pesaclarity/src/features/home/application/health_index_provider.dart';
import 'package:pesaclarity/src/features/insights/application/insights_report.dart';
import 'package:pesaclarity/src/features/insights/application/report_sharer.dart';
import 'package:pesaclarity/src/features/insights/presentation/insights_screen.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';

class _FakeSharer implements ReportSharer {
  final shared = <({Uint8List bytes, String fileName, String subject})>[];

  @override
  Future<void> sharePdf(
    Uint8List bytes, {
    required String fileName,
    required String subject,
  }) async => shared.add((bytes: bytes, fileName: fileName, subject: subject));

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
    required String subject,
  }) async => shared.add((bytes: bytes, fileName: fileName, subject: subject));

  @override
  Future<void> shareFiles(
    List<SharedFile> files, {
    required String subject,
    String? text,
  }) async {
    for (final f in files) {
      await shareFile(
        f.bytes,
        fileName: f.fileName,
        mimeType: f.mimeType,
        subject: subject,
      );
    }
  }
}

Future<void> _seed(AppDatabase db) async {
  final account = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: DateTime.utc(2026),
        ),
      );
  final salary = await db
      .into(db.categories)
      .insert(
        CategoriesCompanion.insert(
          name: 'Test salary',
          type: CategoryType.income,
        ),
      );
  final outings = await db
      .into(db.payees)
      .insert(
        PayeesCompanion.insert(
          displayName: 'Example Lounge',
          leakType: const Value(LeakType.lifestyle),
        ),
      );
  final friend = await db
      .into(db.payees)
      .insert(
        PayeesCompanion.insert(
          displayName: 'John',
          leakType: const Value(LeakType.friends),
        ),
      );

  Future<int> add(
    DateTime at,
    int shillings, {
    TransactionDirection direction = TransactionDirection.outflow,
    TransactionKind kind = TransactionKind.till,
    int? payeeId,
    int? categoryId,
    int fee = 0,
  }) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: account,
          occurredAt: at,
          amountMinor: kes(shillings),
          direction: direction,
          kind: Value(kind),
          payeeId: Value(payeeId),
          categoryOverrideId: Value(categoryId),
          feeMinor: Value(kes(fee)),
          source: TransactionSource.manual,
        ),
      );

  await add(
    eat(2026, 10, 1),
    100000,
    direction: TransactionDirection.inflow,
    kind: TransactionKind.received,
    categoryId: salary,
  );
  final lounge = await add(eat(2026, 10, 10), 12000, payeeId: outings);
  await add(
    eat(2026, 10, 12),
    5000,
    kind: TransactionKind.sent,
    payeeId: friend,
  );
  await add(eat(2026, 10, 14), 20000, fee: 30);
  await add(eat(2026, 9, 10), 6000, payeeId: outings);

  final tag = await db
      .into(db.tags)
      .insert(TagsCompanion.insert(name: 'roadtrip'));
  await db
      .into(db.transactionTags)
      .insert(
        TransactionTagsCompanion.insert(transactionId: lounge, tagId: tag),
      );
}

/// Runs [work] while the app keeps going, as it would on a phone: the
/// screen's own queries and the writes share the database, so neither
/// waits on the other inside the test's fake clock.
Future<T> _drive<T>(WidgetTester tester, Future<T> Function() work) async {
  T? result;
  var done = false;
  unawaited(
    work().then((value) {
      result = value;
      done = true;
    }),
  );
  for (var i = 0; i < 200 && !done; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(done, isTrue, reason: 'the work did not finish');
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }
  return result as T;
}

final _health = HealthIndex.compute(
  HealthInputs(
    month: YearMonth(2026, 9),
    incomeMinor: kes(100000),
    spendingMinor: kes(80000),
    billsDue: 2,
    billsPaidOnTime: 2,
    essentialsMinor: kes(40000),
    savingsBalanceMinor: kes(60000),
    savedMinor: kes(5000),
    debtPaymentsMinor: kes(10000),
    leakageMinor: kes(25000),
    plannedCategories: 4,
    categoriesWithinBudget: 3,
  ),
);

/// Insights' own list: the filter row scrolls sideways as well.
Finder get _list => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

void main() {
  late AppDatabase db;
  late _FakeSharer sharer;
  late List<InsightsReport> reports;

  Future<void> pumpInsights(
    WidgetTester tester, {
    bool realHealth = false,
  }) async {
    // Tall enough that every card is built and its figures read before
    // the test scrolls: the look-back sits above them.
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          // Monday 26 October 2026, 18:00 EAT.
          clockProvider.overrideWithValue(() => DateTime.utc(2026, 10, 26, 15)),
          if (!realHealth)
            healthIndexProvider.overrideWith(
              (ref) async => HealthOnHome(_health, 4),
            ),
          reportSharerProvider.overrideWithValue(sharer),
          reportRendererProvider.overrideWithValue((report) async {
            reports.add(report);
            return Uint8List.fromList(latin1.encode('%PDF-1.4'));
          }),
        ],
        child: MaterialApp.router(
          theme: AppTheme.light,
          routerConfig: GoRouter(
            initialLocation: '/insights',
            routes: [
              GoRoute(
                path: '/insights',
                builder: (_, _) => const InsightsScreen(),
              ),
              GoRoute(
                path: '/activity',
                builder: (_, state) =>
                    Scaffold(body: Text('Activity ${state.uri.query}')),
              ),
              GoRoute(
                path: '/home/profile/accounts/choose',
                builder: (_, _) =>
                    const Scaffold(body: Text('Add or remove accounts')),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    db = openTestDatabase();
    sharer = _FakeSharer();
    reports = [];
  });

  testAppWidgets('shows what changed, spending, leakage, health and tags', (
    tester,
  ) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    // October to the 26th against 1-26 September, under the look-back.
    await tester.scrollUntilVisible(
      find.text('What changed'),
      200,
      scrollable: _list,
    );
    expect(find.text('What changed'), findsOneWidget);
    expect(find.text('Uncategorised up 31,000 on last month'), findsOneWidget);
    expect(find.text('37,000 so far this month'), findsOneWidget);
    expect(find.text('Fees 30 so far'), findsOneWidget);
    expect(find.text('30 more than last month'), findsOneWidget);
    expect(find.text('Money in 100,000 so far'), findsOneWidget);

    // Spending this month by category, and so far against September.
    await tester.scrollUntilVisible(
      find.text('This month so far'),
      200,
      scrollable: _list,
    );
    expect(
      find.bySemanticsLabel(RegExp('Spending by category: .*Fees 30')),
      findsOneWidget,
    );
    expect(find.text('31,030 over last month'), findsOneWidget);
    expect(find.text('Spending, last 6 months'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('Leakage in October'),
      200,
      scrollable: _list,
    );
    // 12,000 lifestyle + 5,000 friends + 30 in fees.
    expect(find.text('17,030'), findsOneWidget);
    expect(find.text('17% of income'), findsOneWidget);
    expect(
      find.text('Up 11,030 on September. Cutting half frees 8,500 a month.'),
      findsOneWidget,
    );
    expect(find.text('Lifestyle 12,000'), findsOneWidget);
    expect(find.text('Where it goes'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('What helps most'),
      200,
      scrollable: _list,
    );
    expect(find.text('Financial Health Index'), findsOneWidget);
    expect(find.text('${_health.score}'), findsOneWidget);
    expect(find.text(_health.bestAction!.message), findsOneWidget);
    expect(find.text('Spend'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('#roadtrip'),
      200,
      scrollable: _list,
    );
    expect(find.text('Tags in October'), findsOneWidget);

    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
  });

  testAppWidgets('a finding opens the transactions behind it', (tester) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    await tester.tap(find.text('Fees 30 so far'));
    await tester.pumpAndSettle();
    expect(
      find.text('Activity type=fees&from=2026-10-01&to=2026-10-26'),
      findsOneWidget,
    );
  });

  testAppWidgets('a category in the ring opens its transactions', (
    tester,
  ) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('slice-0')),
      200,
      scrollable: _list,
    );
    await tester.ensureVisible(find.byKey(const Key('slice-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('slice-0')));
    await tester.pumpAndSettle();
    expect(
      find.text('Activity from=2026-10-01&to=2026-10-26&category=none'),
      findsOneWidget,
    );
  });

  testAppWidgets('a health pillar opens its indicators', (tester) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('pillar-save')),
      200,
      scrollable: _list,
    );
    await tester.ensureVisible(find.byKey(const Key('pillar-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pillar-save')));
    await tester.pumpAndSettle();
    expect(find.text('Emergency cushion'), findsOneWidget);
    expect(find.text('Savings rate'), findsOneWidget);
    expect(
      find.textContaining('Each pillar is worth 25 points'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('pillar-transactions')));
    await tester.pumpAndSettle();
    expect(find.text('Activity from=2026-09-01&to=2026-09-30'), findsOneWidget);
  });

  testAppWidgets('Report builds the PDF and opens the share sheet', (
    tester,
  ) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    await tester.tap(find.text('Report'));
    await tester.pumpAndSettle();

    final report = reports.single;
    expect(report.summary.current.leakageMinor, kes(17030));
    expect(report.health, same(_health));
    expect(report.healthChange, 4);
    expect(report.tags.single, (name: 'roadtrip', spendingMinor: kes(12000)));

    final shared = sharer.shared.single;
    expect(shared.fileName, 'pesa-clarity-report-2026-10.pdf');
    expect(shared.subject, 'Pesa Clarity report, October 2026');
    expect(latin1.decode(shared.bytes), '%PDF-1.4');
  });

  testAppWidgets('explains itself before there are transactions', (
    tester,
  ) async {
    await pumpInsights(tester);
    expect(find.text('Your insights show here'), findsOneWidget);
    expect(find.text('Financial Health Index'), findsNothing);
    await tester.scrollUntilVisible(
      find.textContaining('Tag a transaction'),
      200,
      scrollable: _list,
    );
    expect(find.textContaining('Tag a transaction'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Choose my accounts'),
      -200,
      scrollable: _list,
    );
    await tester.tap(find.text('Choose my accounts'));
    await tester.pumpAndSettle();
    expect(find.text('Add or remove accounts'), findsOneWidget);
  });

  testAppWidgets(
    'opened before anything was read, fills as transactions come and are '
    'sorted',
    (tester) async {
      await pumpInsights(tester, realHealth: true);
      expect(find.text('Your insights show here'), findsOneWidget);

      // Accounts chosen and messages read while the tab stays open; one
      // sorted by hand on Activity.
      await _drive(tester, () async {
        await _seed(db);
        final food = await db
            .into(db.categories)
            .insert(
              CategoriesCompanion.insert(
                name: 'Test food',
                type: CategoryType.expense,
              ),
            );
        await (db.update(db.transactions)
              ..where((t) => t.amountMinor.equals(kes(20000))))
            .write(TransactionsCompanion(categoryOverrideId: Value(food)));
      });

      // Activity has them, this month and last.
      final container = ProviderScope.containerOf(
        tester.element(find.byType(InsightsScreen)),
      );
      final activity = await _drive(
        tester,
        () => container.read(
          activityEntriesProvider(CalendarDate(2026, 9, 1)).future,
        ),
      );
      expect(activity, hasLength(5));

      expect(find.text('Your insights show here'), findsNothing);
      expect(find.text('What changed'), findsOneWidget);
      expect(find.text('Fees 30 so far'), findsOneWidget);
      expect(find.text('Money in 100,000 so far'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('This month so far'),
        200,
        scrollable: _list,
      );
      expect(
        find.bySemanticsLabel(RegExp('Spending by category: .*Test food')),
        findsOneWidget,
      );

      await tester.scrollUntilVisible(
        find.text('Leakage in October'),
        200,
        scrollable: _list,
      );
      expect(find.text('17,030'), findsOneWidget);
      expect(find.text('17% of income'), findsOneWidget);

      // September, the last full month, is scored.
      await tester.scrollUntilVisible(
        find.byKey(const Key('pillar-save')),
        200,
        scrollable: _list,
      );
      expect(find.text('September 2026'), findsOneWidget);
      expect(
        find.textContaining('Your score shows once a full month'),
        findsNothing,
      );

      await tester.scrollUntilVisible(
        find.text('#roadtrip'),
        200,
        scrollable: _list,
      );
      expect(find.text('Tags in October'), findsOneWidget);
    },
  );

  testAppWidgets('the time filter switches the charts, findings and trend', (
    tester,
  ) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);

    Future<void> pickTime(String name) async {
      await tester.tap(find.byKey(const Key('insights-time')));
      await settleFrames(tester);
      await tester.tap(find.byKey(Key('choice-$name')));
      await settleFrames(tester);
      await tester.ensureVisible(find.byKey(const Key('insights-time-show')));
      await settleFrames(tester);
      await tester.tap(find.byKey(const Key('insights-time-show')));
      await settleFrames(tester);
    }

    // No Week / Month / Year switch: the time chip does it.
    expect(find.byKey(const Key('chart-period')), findsNothing);
    expect(find.text('This month'), findsWidgets);
    await pickTime('This week');
    // Monday the 26th: nothing spent yet this week, nothing last week.
    expect(find.text('This week so far'), findsOneWidget);
    expect(
      find.text('Spending for this week shows here as it comes in.'),
      findsOneWidget,
    );

    await pickTime('This year');
    expect(find.text('This year so far'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp('Spending by category: .*Fees 30')),
      findsOneWidget,
    );

    // The year shows month by month; a month opens its spending.
    await tester.scrollUntilVisible(
      find.text('Spending, last 6 months'),
      200,
      scrollable: _list,
    );
    await tester.ensureVisible(find.byKey(const Key('trend-4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('trend-4')));
    await tester.pumpAndSettle();
    expect(
      find.text('Activity type=spending&from=2026-09-01&to=2026-09-30'),
      findsOneWidget,
    );
  });

  testAppWidgets('the arrows step a month and the look-back follows', (
    tester,
  ) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);
    // This month is October 2026: no later month to step to.
    String shown() =>
        tester.widget<Text>(find.byKey(const Key('look-back-month'))).data!;
    expect(shown(), 'October 2026');
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('look-back-next')))
          .onPressed,
      isNull,
    );
    expect(find.byKey(const Key('look-back-spent')), findsOneWidget);
    expect(find.text('Against September'), findsOneWidget);
    // The change against the month before, in words.
    expect(
      find.textContaining(RegExp(r'^([\d,]+ (more|less)|Same)$')),
      findsOneWidget,
    );
    expect(find.text('Average a day'), findsOneWidget);
    expect(find.text('Biggest payments'), findsOneWidget);
    // No row of month pills: the arrows do it.
    expect(find.byType(ChoiceChip), findsNothing);
    // This month leads with what is left and the runway, as of now.
    expect(find.text('Runway at this pace'), findsOneWidget);

    await tester.tap(find.byKey(const Key('look-back-previous')));
    await settleFrames(tester);
    expect(shown(), 'September 2026');
    expect(find.text('Against August'), findsOneWidget);
    // Figures about now stay off a past month.
    expect(find.text('Runway at this pace'), findsNothing);

    await tester.tap(find.byKey(const Key('look-back-next')));
    await settleFrames(tester);
    expect(find.text('Runway at this pace'), findsOneWidget);
  });

  for (final scale in [1.0, 1.3]) {
    testAppWidgets('the filters keep to one row at 360 wide, ${scale}x text', (
      tester,
    ) async {
      await tester.runAsync(() => _seed(db));
      await pumpInsights(tester);
      tester.view.physicalSize = const Size(360, 800);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await settleFrames(tester);
      final top = [
        for (final k in ['accounts', 'flow'])
          tester.getTopLeft(find.byKey(Key('insights-filter-$k'))).dy,
      ];
      expect(top.toSet(), hasLength(1));
      expect(find.text('Accounts'), findsOneWidget);
      expect(find.text('Out'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testAppWidgets('money in shows income by category', (tester) async {
    await tester.runAsync(() => _seed(db));
    await pumpInsights(tester);
    await tester.tap(find.byKey(const Key('insights-filter-flow')));
    await settleFrames(tester);
    await tester.tap(find.byKey(const Key('choice-Money in')));
    await settleFrames(tester);
    await tester.ensureVisible(find.byKey(const Key('insights-flow-show')));
    await settleFrames(tester);
    await tester.tap(find.byKey(const Key('insights-flow-show')));
    await settleFrames(tester);
    expect(find.text('Money in'), findsWidgets);
    expect(find.text('This month so far'), findsOneWidget);
  });
}
