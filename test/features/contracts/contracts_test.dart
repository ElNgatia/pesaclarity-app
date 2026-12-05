import 'dart:async';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/contracts_repository.dart';
import 'package:pesaclarity/src/data/repositories/hours_repository.dart';
import 'package:pesaclarity/src/data/repositories/invoices_repository.dart';
import 'package:pesaclarity/src/domain/accounts/bank_details.dart';
import 'package:pesaclarity/src/domain/hours/contract.dart';
import 'package:pesaclarity/src/domain/hours/engagement.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/contracts/application/contract_providers.dart';
import 'package:pesaclarity/src/features/contracts/application/engagement_providers.dart';
import 'package:pesaclarity/src/features/contracts/presentation/contract_invoice_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/contract_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/job_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/retainer_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/time_screen.dart';
import 'package:pesaclarity/src/features/insights/application/report_sharer.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_sender.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/theme/app_theme.dart';
import 'package:pesaclarity/src/theme/pesa_colors.dart';

import '../../domain/fixtures.dart';
import '../../helpers/test_app.dart';

const _space = Space(
  id: 'consult',
  name: 'Amina Consulting',
  kind: SpaceKind.business,
);

class _Files implements ReportSharer {
  final files = <String>[];

  @override
  Future<void> sharePdf(
    Uint8List bytes, {
    required String fileName,
    required String subject,
  }) async => files.add(fileName);

  @override
  Future<void> shareFile(
    Uint8List bytes, {
    required String fileName,
    required String mimeType,
    required String subject,
  }) async => files.add(fileName);

  @override
  Future<void> shareFiles(
    List<SharedFile> files, {
    required String subject,
    String? text,
  }) async => this.files.addAll(files.map((f) => f.fileName));
}

void main() {
  late AppDatabase db;
  late _Files files;
  final now = eat(2026, 11, 30, 17);

  setUp(() {
    db = openTestDatabase();
    files = _Files();
  });

  Future<ProviderContainer> pump(
    WidgetTester tester,
    Widget screen, {
    Widget? under,
  }) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        activeSpaceProvider.overrideWithValue(_space),
        reportSharerProvider.overrideWithValue(files),
        invoiceRendererProvider.overrideWithValue(
          (doc, {withInvoice = true, withTimesheet = true}) async =>
              Uint8List.fromList([37, 80]),
        ),
      ],
    );
    addTearDown(c.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => under ?? screen,
          routes: [GoRoute(path: 'next', builder: (_, _) => screen)],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    if (under != null) unawaited(router.push('/next'));
    await settleFrames(tester);
    return c;
  }

  Future<Contract> contract(ProviderContainer c, {int? account}) async {
    final repo = c.read(contractsRepositoryProvider);
    await repo.save(
      Contract(
        client: 'Darkzel Solutions Ltd',
        currency: 'USD',
        rateMinor: 25000,
        minDays: 20,
        maxDays: 22,
        withholdingRate: 500,
        payIntoAccountId: account,
        projects: const [
          ContractProject(name: 'ETL pipeline'),
          ContractProject(name: 'Backend'),
          ContractProject(name: 'AI system'),
        ],
      ),
      at: now,
    );
    return (await repo.all()).single;
  }

  Future<void> log(
    ProviderContainer c,
    ContractProject p,
    CalendarDate day,
    int hours,
  ) => c
      .read(hoursRepositoryProvider)
      .log(
        client: 'Darkzel Solutions Ltd',
        what: p.name,
        project: p.name,
        day: day,
        minutes: hours * 60,
        at: now,
        projectId: p.id,
      );

  testAppWidgets('the contract form keeps the contract and its projects', (
    tester,
  ) async {
    final c = await pump(
      tester,
      const ContractScreen(client: 'Darkzel Solutions Ltd'),
    );
    expect(find.text('New contract'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('contract-currency')), 'USD');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('contract-rate')),
        matching: find.byType(TextField),
      ),
      '250',
    );
    await tester.enterText(find.byKey(const Key('contract-min-days')), '20');
    await tester.enterText(find.byKey(const Key('contract-max-days')), '22');
    await tester.enterText(
      find.byKey(const Key('contract-project-0')),
      'ETL pipeline',
    );
    await tester.tap(find.byKey(const Key('contract-add-project')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('contract-project-1')),
      'Backend',
    );
    await tester.ensureVisible(find.byKey(const Key('contract-save')));
    await tester.tap(find.byKey(const Key('contract-save')));
    await settleFrames(tester);

    final saved = (await c.read(contractsRepositoryProvider).all()).single;
    expect(saved.client, 'Darkzel Solutions Ltd');
    expect(saved.currency, 'USD');
    expect(saved.pricing, ContractPricing.byDay);
    expect(saved.rateMinor, 25000);
    expect(saved.hoursPerDay, 8);
    expect(saved.partDay, PartDay.exactHours);
    expect((saved.minDays, saved.maxDays), (20, 22));
    expect(saved.withholdingRate, 500);
    expect(saved.dueDays, 15);
    expect(saved.projects.map((p) => p.name), ['ETL pipeline', 'Backend']);
  });

  testAppWidgets('fill the month: empty weekdays to the minimum, logged days '
      'kept', (tester) async {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final k = await contract(c);
    final etl = k.projects[0];
    final backend = k.projects[1];
    await log(c, backend, CalendarDate(2026, 11, 2), 5);
    c.dispose();

    final app = await pump(tester, const TimeScreen());
    expect(find.text('0.6 of 20–22'), findsOneWidget);
    // Backend was logged last, so the fill goes on it.
    await tester.tap(find.byKey(const Key('time-fill')));
    await settleFrames(tester);
    // The sheet starts on the minimum.
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('time-fill-days')))
          .controller!
          .text,
      '20',
    );
    await tester.tap(find.byKey(const Key('time-fill-go')));
    await settleFrames(tester);

    final entries = await app
        .read(hoursRepositoryProvider)
        .between(CalendarDate(2026, 11, 1), CalendarDate(2026, 12, 1));
    final mon = entries.where((e) => e.day == CalendarDate(2026, 11, 2));
    expect(mon.single.minutes, 300);
    expect(entries.every((e) => e.day.weekday <= DateTime.friday), isTrue);
    expect(entries.every((e) => e.projectId == backend.id), isTrue);
    expect(entries.where((e) => e.projectId == etl.id), isEmpty);
    // 5 h, 19 days of 8 h and a last 3 h make 20 days exactly.
    expect(entries.length, 21);
    expect(entries.fold(0, (sum, e) => sum + e.minutes), 20 * 480);
    expect(find.text('20 of 20–22'), findsOneWidget);

    // A second fill adds nothing: the minimum is reached.
    await tester.tap(find.byKey(const Key('time-fill')));
    await settleFrames(tester);
    await tester.tap(find.byKey(const Key('time-fill-go')));
    await settleFrames(tester);
    expect(
      (await app
              .read(hoursRepositoryProvider)
              .between(CalendarDate(2026, 11, 1), CalendarDate(2026, 12, 1)))
          .length,
      21,
    );

    // Tapping a cell sets its hours.
    await tester.tap(find.byKey(Key('time-cell-3-${etl.id}')));
    await settleFrames(tester);
    await tester.enterText(find.byKey(const Key('time-sheet-hours')), '3');
    await tester.tap(find.byKey(const Key('time-sheet-save')));
    await settleFrames(tester);
    final tue =
        (await app
                .read(hoursRepositoryProvider)
                .between(CalendarDate(2026, 11, 3), CalendarDate(2026, 11, 4)))
            .where((e) => e.projectId == etl.id);
    expect(tue.single.minutes, 180);
  });

  testAppWidgets('the invoice: a line a project, withholding, pay to, and '
      'its hours lock', (tester) async {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'Equity Bank',
            type: AccountType.bank,
            currency: const Value('USD'),
            reference: const Value('0180212344417'),
            openingDate: eat(2026, 1, 1, 0),
          ),
        );
    final k = await contract(c, account: account);
    final days = [
      for (var d = CalendarDate(2026, 11, 2); d.month == 11; d = d.addDays(1))
        if (d.weekday <= DateTime.friday) d,
    ];
    // ETL 51 h, Backend 58 h, AI 32 h.
    for (final (p, hours) in [(0, 51), (1, 58), (2, 32)]) {
      var left = hours;
      for (final d in days) {
        if (left <= 0) break;
        final h = left >= 3 ? 3 : left;
        await log(c, k.projects[p], d, h);
        left -= h;
      }
    }
    c.dispose();

    final app = await pump(
      tester,
      ContractInvoiceScreen(contractId: k.id!, month: YearMonth(2026, 11)),
      under: const TimeScreen(),
    );
    expect(find.text('6.375 days × 250'), findsOneWidget);
    expect(find.text('1,593.75'), findsOneWidget);
    expect(find.text('7.25 days × 250'), findsOneWidget);
    expect(find.text('1,812.50'), findsOneWidget);
    expect(find.text('4 days × 250'), findsOneWidget);
    expect(find.text('1,000'), findsOneWidget);
    expect(find.text('USD 4,406.25'), findsOneWidget);
    expect(find.text('17.625 days · 141 h'), findsOneWidget);
    expect(find.text('−220.31'), findsOneWidget);
    expect(find.text('USD 4,185.94'), findsOneWidget);
    expect(
      find.text('Equity Bank · USD account · A/c 01802***4417'),
      findsOneWidget,
    );

    await tester.ensureVisible(find.byKey(const Key('contract-send')));
    await tester.tap(find.byKey(const Key('contract-send')));
    await settleFrames(tester);
    expect(find.byKey(const Key('invoice-share')), findsOneWidget);

    final invoice = (await app.read(invoicesRepositoryProvider).all()).single;
    expect(invoice.currency, 'USD');
    expect(invoice.totals.totalMinor, 440625);
    expect(invoice.totals.toPayMinor, 418594);
    expect(invoice.lines.map((l) => l.name), [
      'ETL pipeline',
      'Backend',
      'AI system',
    ]);
    expect(invoice.payTo, 'Equity Bank · USD account · A/c 0180212344417');
    final hours = await app.read(hoursRepositoryProvider).unbilled();
    expect(hours, isEmpty, reason: 'the month is on the invoice');

    // Back on Time, an invoiced cell cannot change.
    Navigator.of(tester.element(find.byKey(const Key('invoice-share')))).pop();
    await settleFrames(tester);
    expect(find.byType(TimeScreen), findsOneWidget);
    await tester.tap(find.byKey(Key('time-cell-2-${k.projects[0].id}')));
    await settleFrames(tester);
    expect(find.textContaining("can't change"), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('time-invoice')))
          .onPressed,
      isNull,
    );
  });

  testAppWidgets('fill the month to a target of your own, remembered', (
    tester,
  ) async {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    await contract(c);
    c.dispose();

    final app = await pump(tester, const TimeScreen());
    await tester.tap(find.byKey(const Key('time-fill')));
    await settleFrames(tester);
    await tester.enterText(find.byKey(const Key('time-fill-days')), '30');
    await tester.tap(find.byKey(const Key('time-fill-go')));
    await settleFrames(tester);
    expect(find.textContaining('from 0 to 21'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('time-fill-days')), '18.5');
    await tester.tap(find.byKey(const Key('time-fill-go')));
    await settleFrames(tester);
    final entries = await app
        .read(hoursRepositoryProvider)
        .between(CalendarDate(2026, 11, 1), CalendarDate(2026, 12, 1));
    expect(entries.length, 19);
    expect(entries.fold(0, (sum, e) => sum + e.minutes), 18 * 480 + 240);
    expect(find.text('18.5 of 20–22'), findsOneWidget);

    // The sheet starts on the last target next time; 0 fills nothing.
    await tester.tap(find.byKey(const Key('time-fill')));
    await settleFrames(tester);
    expect(
      tester
          .widget<TextFormField>(find.byKey(const Key('time-fill-days')))
          .controller!
          .text,
      '18.5',
    );
    await tester.enterText(find.byKey(const Key('time-fill-days')), '0');
    await tester.tap(find.byKey(const Key('time-fill-go')));
    await settleFrames(tester);
    expect(
      (await app
              .read(hoursRepositoryProvider)
              .between(CalendarDate(2026, 11, 1), CalendarDate(2026, 12, 1)))
          .length,
      19,
    );
  });

  testAppWidgets('a project in another currency gets its own invoice, with '
      "the contract's withholding and the bank details", (tester) async {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final account = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'Equity Bank',
            type: AccountType.bank,
            currency: const Value('USD'),
            reference: const Value('0180212344417'),
            openingDate: eat(2026, 1, 1, 0),
          ),
        );
    final repo = c.read(contractsRepositoryProvider);
    await repo.save(
      Contract(
        client: 'Darkzel Solutions Ltd',
        currency: 'USD',
        rateMinor: 25000,
        withholdingRate: 300,
        payIntoAccountId: account,
        projects: const [
          ContractProject(name: 'ETL pipeline'),
          ContractProject(
            name: 'Local support',
            rateMinor: 2000000,
            currency: 'KES',
          ),
        ],
      ),
      at: now,
    );
    final k = (await repo.all()).single;
    await log(c, k.projects[0], CalendarDate(2026, 11, 2), 8);
    await log(c, k.projects[1], CalendarDate(2026, 11, 3), 8);
    await c
        .read(contractActionsProvider)
        .saveBankDetails(
          account,
          const BankDetails(
            bankName: 'Equity Bank',
            branch: 'Westlands',
            swift: 'EQBLKENA',
            accountName: 'Amina Consulting',
          ),
        );
    c.dispose();

    final app = await pump(
      tester,
      ContractInvoiceScreen(
        contractId: k.id!,
        month: YearMonth(2026, 11),
        currency: 'KES',
      ),
      under: const TimeScreen(),
    );
    expect(find.text('Local support'), findsOneWidget);
    expect(find.text('ETL pipeline'), findsNothing);
    expect(find.text('Withholding 3%'), findsOneWidget);
    // On screen the number stays masked.
    expect(
      find.text('Equity Bank · USD account · A/c 01802***4417'),
      findsOneWidget,
    );
    expect(find.textContaining('0180212344417'), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('contract-send')));
    await tester.tap(find.byKey(const Key('contract-send')));
    await settleFrames(tester);

    final invoice = (await app.read(invoicesRepositoryProvider).all()).single;
    expect(invoice.currency, 'KES');
    expect(invoice.lines.single.name, 'Local support');
    expect(invoice.withholdingRate, 300);
    expect(
      invoice.payTo,
      'Equity Bank · USD account · A/c 0180212344417\n'
      'Bank: Equity Bank · Branch: Westlands\n'
      'SWIFT/BIC: EQBLKENA\n'
      'Account name: Amina Consulting',
    );
    // The USD project is still to bill on its own invoice.
    final unbilled = await app.read(hoursRepositoryProvider).unbilled();
    expect(unbilled.single.projectId, k.projects[0].id);

    // Back on Time: the grid's header takes the darker muted colour, for
    // contrast, and the USD hours have their own invoice.
    Navigator.of(tester.element(find.byKey(const Key('invoice-share')))).pop();
    await settleFrames(tester);
    final day = tester.element(find.text('Day'));
    expect(
      tester.widget<Text>(find.text('Day')).style!.color,
      PesaColors.of(day).mutedSmall(Theme.of(day).colorScheme.onSurface),
    );
    expect(find.text("Make November's invoice"), findsOneWidget);
  });

  testAppWidgets('Make invoice offers one a currency', (tester) async {
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final repo = c.read(contractsRepositoryProvider);
    await repo.save(
      const Contract(
        client: 'Darkzel Solutions Ltd',
        currency: 'USD',
        rateMinor: 25000,
        projects: [
          ContractProject(name: 'ETL pipeline'),
          ContractProject(
            name: 'Local support',
            rateMinor: 2000000,
            currency: 'KES',
          ),
        ],
      ),
      at: now,
    );
    final k = (await repo.all()).single;
    await log(c, k.projects[0], CalendarDate(2026, 11, 2), 8);
    await log(c, k.projects[1], CalendarDate(2026, 11, 3), 8);
    c.dispose();

    await pump(tester, const TimeScreen());
    expect(find.byKey(const Key('time-invoice')), findsNothing);
    expect(find.text("Make November's USD invoice"), findsOneWidget);
    expect(find.text("Make November's KES invoice"), findsOneWidget);
    expect(find.byKey(const Key('time-days')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('time-days'))).data,
      '2',
      reason: 'days worked count every currency',
    );
  });

  testAppWidgets('the month grid keeps the day put and scrolls the rest to '
      'Hrs at 2x text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final c = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final k = await contract(c);
    await log(c, k.projects[2], CalendarDate(2026, 11, 2), 5);
    c.dispose();
    await pump(tester, const TimeScreen());

    final card = tester.getRect(
      find.ancestor(of: find.text('Hrs'), matching: find.byType(Card)),
    );
    final day = find.text('Mon 2');
    final dayAt = tester.getRect(day);
    // Before scrolling, Hrs is past the card's right edge.
    expect(tester.getRect(find.text('Hrs')).right, greaterThan(card.right));

    await tester.drag(
      find.byKey(const Key('time-grid-scroll')),
      const Offset(-2000, 0),
    );
    await settleFrames(tester);
    final hrs = tester.getRect(find.text('Hrs'));
    expect(hrs.left, greaterThanOrEqualTo(card.left));
    expect(hrs.right, lessThanOrEqualTo(card.right));
    expect(find.text('Hrs').hitTestable(), findsOneWidget);
    expect(find.text('5').hitTestable(), findsNWidgets(2));
    // The day column stays where it was.
    expect(tester.getRect(day), dayAt);
    expect(day.hitTestable(), findsOneWidget);
  });

  Future<Contract> retainer(ProviderContainer c) async {
    final repo = c.read(contractsRepositoryProvider);
    await repo.save(
      const Contract(
        client: 'Kamau Ltd',
        currency: 'KES',
        pricing: ContractPricing.retainer,
        rateMinor: 450000,
        feeMinor: 9000000,
        includedMinutes: 20 * 60,
        projects: [ContractProject(name: 'Advisory')],
      ),
      at: now,
    );
    final k = (await repo.all()).single;
    for (final (day, h) in [(2, 10), (3, 10), (4, 6)]) {
      await c
          .read(hoursRepositoryProvider)
          .log(
            client: k.client,
            what: 'Advisory',
            project: 'Advisory',
            day: CalendarDate(2026, 11, day),
            minutes: h * 60,
            at: now,
            projectId: k.projects.single.id,
          );
    }
    return k;
  }

  testAppWidgets('the contract form keeps a retainer: fee, hours, rate '
      'over, rollover and invoice day', (tester) async {
    final c = await pump(tester, const ContractScreen(client: 'Kamau Ltd'));
    await tester.tap(find.byKey(const Key('contract-pricing')));
    await settleFrames(tester);
    await tester.tap(find.text('A monthly retainer').last);
    await settleFrames(tester);
    expect(find.byKey(const Key('contract-min-days')), findsNothing);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('contract-fee')),
        matching: find.byType(TextField),
      ),
      '90000',
    );
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('contract-rate')),
        matching: find.byType(TextField),
      ),
      '4500',
    );
    await tester.enterText(find.byKey(const Key('contract-included')), '20');
    await tester.enterText(find.byKey(const Key('contract-invoice-day')), '1');
    await tester.tap(find.byKey(const Key('contract-rollover')));
    await settleFrames(tester);
    await tester.tap(find.text(Rollover.nextMonth.label).last);
    await settleFrames(tester);
    await tester.enterText(
      find.byKey(const Key('contract-project-0')),
      'Advisory',
    );
    await tester.ensureVisible(find.byKey(const Key('contract-save')));
    await tester.tap(find.byKey(const Key('contract-save')));
    await settleFrames(tester);

    final saved = (await c.read(contractsRepositoryProvider).all()).single;
    expect(saved.pricing, ContractPricing.retainer);
    expect(saved.feeMinor, 9000000);
    expect(saved.rateMinor, 450000);
    expect(saved.includedMinutes, 20 * 60);
    expect(saved.rollover, Rollover.nextMonth);
    expect(saved.invoiceDay, 1);
    expect((saved.minDays, saved.maxDays), (null, null));
  });

  testAppWidgets("a retainer's month: hours of the cap and the extra hours", (
    tester,
  ) async {
    final setup = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final k = await retainer(setup);
    setup.dispose();
    await pump(
      tester,
      RetainerScreen(contractId: k.id!, month: YearMonth(2026, 11)),
    );
    expect(find.text('26 of 20 hours'), findsOneWidget);
    expect(
      find.text('6 hours over the cap, billed at KES 4,500 an hour'),
      findsOneWidget,
    );
    expect(find.text('Extra 6 h × 4,500'), findsOneWidget);
    expect(find.text('KES 27,000'), findsOneWidget);
    expect(find.text('1st'), findsOneWidget);
    expect(find.text('Preview December invoice'), findsOneWidget);
  });

  testAppWidgets("a retainer's invoice: the fee and the extra hours, and "
      'its hours lock', (tester) async {
    final setup = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(db)],
    );
    final k = await retainer(setup);
    setup.dispose();
    final c = await pump(
      tester,
      ContractInvoiceScreen(contractId: k.id!, month: YearMonth(2026, 11)),
    );
    expect(find.text('Monthly fee'), findsOneWidget);
    expect(find.text('Extra hours'), findsOneWidget);
    expect(find.text('KES 117,000.00'), findsWidgets);
    await tester.tap(find.byKey(const Key('contract-send')));
    await settleFrames(tester);

    final invoice = (await c.read(invoicesRepositoryProvider).all()).single;
    expect(invoice.billsFor, 'retainer:${k.id}:202611');
    expect(invoice.totals.feesMinor, 11700000);
    expect(invoice.lines.map((l) => l.amountMinor), [9000000, 2700000]);
    expect(await c.read(hoursRepositoryProvider).unbilled(), isEmpty);
    final month = await c.refresh(
      contractMonthProvider((contract: k.id!, month: YearMonth(2026, 11)))
          .future,
    );
    expect(month!.retainerInvoiced, isTrue);
    expect(month.currenciesToBill, isEmpty);
  });

  testAppWidgets('a job by milestones: mark done to invoice, done to invoice '
      'later, a change, and what is held back on its own invoice', (
    tester,
  ) async {
    final setup = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        activeSpaceProvider.overrideWithValue(_space),
      ],
    );
    final id = await setup
        .read(engagementActionsProvider)
        .save(
          const Engagement(
            client: 'Wanjiru Crafts',
            name: 'Shop website',
            currency: 'KES',
            quoteMinor: 40000000,
            retention: 1000,
            milestones: [
              Milestone(name: 'Deposit', percent: 3000),
              Milestone(name: 'Design done', percent: 2000),
              Milestone(name: 'Site live', percent: 4000),
            ],
          ),
        );
    setup.dispose();
    final c = await pump(tester, JobScreen(jobId: id));
    expect(find.text('Deposit 30%'), findsOneWidget);

    // A change grows every share.
    await tester.tap(find.byKey(const Key('job-add-change')));
    await settleFrames(tester);
    await tester.enterText(find.byKey(const Key('change-name')), 'Blog');
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('change-amount')),
        matching: find.byType(TextField),
      ),
      '45000',
    );
    await tester.tap(find.byKey(const Key('change-save')));
    await settleFrames(tester);
    expect(find.text('Quoted KES 400,000 · 1 change +45,000'), findsOneWidget);
    expect(find.text('133,500'), findsOneWidget);
    expect(find.text('Deposit: invoice 133,500'), findsOneWidget);

    await tester.tap(find.byKey(const Key('job-mark-done')));
    await settleFrames(tester);
    var invoices = await c.read(invoicesRepositoryProvider).all();
    expect(invoices.single.totals.feesMinor, 13350000);
    expect(invoices.single.lines.single.name, 'Shop website: Deposit');
    expect(invoices.single.lines.single.detail, '30% of 445,000');

    // Done now, invoiced later: it waits on Today's To bill.
    await tester.tap(find.byKey(const Key('job-done-later')));
    await settleFrames(tester);
    final toBill = await c.refresh(otherToBillProvider.future);
    expect(toBill.single.label, 'Shop website: Design done');
    expect(toBill.single.amount.minorUnits, 8900000);
    expect(find.text('Design done: invoice 89,000'), findsOneWidget);
    await tester.tap(find.byKey(const Key('job-invoice')));
    await settleFrames(tester);
    expect(await c.refresh(otherToBillProvider.future), isEmpty);

    // The last milestone done: what is held back gets its own invoice,
    // due 60 days on.
    await tester.tap(find.byKey(const Key('job-mark-done')));
    await settleFrames(tester);
    invoices = await c.read(invoicesRepositoryProvider).all();
    expect(invoices.map((i) => i.totals.feesMinor), [
      4450000,
      17800000,
      8900000,
      13350000,
    ]);
    final held = invoices.first;
    expect(held.dueOn, CalendarDate(2026, 11, 30).addDays(60));
    expect(find.byKey(const Key('job-mark-done')), findsNothing);
  });
}
