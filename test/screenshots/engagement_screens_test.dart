// How a services business charges, a monthly retainer and a job paid by
// milestones, with made-up figures (README, Screenshots). The
// accessibility check reads them at large text too.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/contracts_repository.dart';
import 'package:pesaclarity/src/data/repositories/hours_repository.dart';
import 'package:pesaclarity/src/domain/hours/contract.dart';
import 'package:pesaclarity/src/domain/hours/engagement.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/contracts/application/engagement_providers.dart';
import 'package:pesaclarity/src/features/contracts/presentation/contract_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/job_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/retainer_screen.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_providers.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/features/spaces/presentation/business_setup_screens.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

final _now = eat(2026, 12, 18, 17);

const _space = Space(
  id: 'consult',
  name: 'Amina Consulting',
  kind: SpaceKind.business,
);

List<Override> _overrides(AppDatabase db) => [
  appDatabaseProvider.overrideWithValue(db),
  clockProvider.overrideWithValue(() => _now),
  activeSpaceProvider.overrideWithValue(_space),
];

/// Kamau Ltd's retainer: KES 90,000 for 20 hours, 4,500 an hour over, and
/// 26 hours in December.
Future<int> _retainer(AppDatabase db) async {
  final contracts = DriftContractsRepository(db);
  await contracts.save(
    const Contract(
      client: 'Kamau Ltd',
      currency: 'KES',
      pricing: ContractPricing.retainer,
      rateMinor: 450000,
      feeMinor: 9000000,
      includedMinutes: 20 * 60,
      projects: [ContractProject(name: 'Advisory')],
    ),
    at: _now,
  );
  final k = (await contracts.all()).single;
  final hours = DriftHoursRepository(db);
  for (final (day, h) in [(1, 6), (4, 5), (9, 6), (11, 4), (16, 5)]) {
    await hours.log(
      client: k.client,
      what: 'Advisory',
      project: 'Advisory',
      day: CalendarDate(2026, 12, day),
      minutes: h * 60,
      at: _now,
      projectId: k.projects.single.id,
    );
  }
  return k.id!;
}

/// The shop website: 400,000 quoted, two changes for 45,000, the deposit
/// and design paid, and 10% held back.
Future<int> _job(AppDatabase db) async {
  final c = ProviderContainer(overrides: _overrides(db));
  addTearDown(c.dispose);
  final mpesa = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'M-Pesa',
          type: AccountType.mpesa,
          openingDate: eat(2026, 1, 1, 0),
        ),
      );
  final actions = c.read(engagementActionsProvider);
  final id = await actions.save(
    const Engagement(
      client: 'Wanjiru Crafts',
      name: 'Shop website',
      currency: 'KES',
      quoteMinor: 40000000,
      retention: 1000,
      changes: [
        JobChange(name: 'Blog', amountMinor: 2500000),
        JobChange(name: 'M-Pesa checkout', amountMinor: 2000000),
      ],
      milestones: [
        Milestone(name: 'Deposit', percent: 3000),
        Milestone(name: 'Design done', percent: 2000),
        Milestone(name: 'Site live', percent: 4000),
      ],
    ),
  );
  for (final amount in [13350000, 8900000]) {
    final view = (await c.refresh(jobViewsProvider.future))
        .singleWhere((v) => v.job.id == id);
    await actions.markDone(view, view.next!);
    await db
        .into(db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: mpesa,
            occurredAt: _now,
            amountMinor: amount,
            direction: TransactionDirection.inflow,
            kind: const Value(TransactionKind.received),
            source: TransactionSource.sms,
            counterpartyName: const Value('WANJIRU CRAFTS'),
          ),
        );
    await c.read(invoicesControllerProvider).matchPayments();
  }
  return id;
}

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget Function(int) screen, {
    Future<int> Function(AppDatabase db)? seed,
  }) async {
    final db = openTestDatabase();
    final id = seed == null ? 0 : (await tester.runAsync(() => seed(db)))!;
    await tester.pumpWidget(
      ProviderScope(overrides: _overrides(db), child: shotApp(screen(id))),
    );
    await settleFrames(tester);
    await snap(tester);
  }

  screenshot(
    'how-you-charge',
    (tester) => show(tester, (_) => const HowYouChargeScreen()),
  );
  screenshot(
    'retainer-contract',
    (tester) => show(
      tester,
      (_) => const ContractScreen(client: 'Kamau Ltd'),
      seed: _retainer,
    ),
  );
  screenshot(
    'retainer',
    (tester) => show(
      tester,
      (id) => RetainerScreen(contractId: id, month: YearMonth(2026, 12)),
      seed: _retainer,
    ),
  );
  screenshot(
    'job',
    (tester) => show(tester, (id) => JobScreen(jobId: id), seed: _job),
  );
  screenshot(
    'job-form',
    (tester) => show(
      tester,
      (id) => JobFormScreen(client: '', jobId: id),
      seed: _job,
    ),
  );
}
