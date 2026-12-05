// A consultant's contract, its month of time and its invoice, with made-up
// figures (README, Screenshots). The accessibility check reads them at
// large text too.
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
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/contracts/presentation/contract_invoice_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/contract_screen.dart';
import 'package:pesaclarity/src/features/contracts/presentation/time_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

final _now = eat(2026, 11, 27, 17);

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

/// The mockup's November: ETL 51 h, Backend 58 h, AI 32 h.
Future<int> _seed(AppDatabase db) async {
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
  final contracts = DriftContractsRepository(db);
  await contracts.save(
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
    at: _now,
  );
  final k = (await contracts.all()).single;
  final hours = DriftHoursRepository(db);
  final days = [
    for (var d = CalendarDate(2026, 11, 2); d.month == 11; d = d.addDays(1))
      if (d.weekday <= DateTime.friday) d,
  ];
  for (final (p, total) in [(0, 51), (1, 58), (2, 32)]) {
    var left = total;
    for (final d in days) {
      if (left <= 0) break;
      final h = left >= 3 ? 3 : left;
      await hours.log(
        client: k.client,
        what: k.projects[p].name,
        project: k.projects[p].name,
        day: d,
        minutes: h * 60,
        at: _now,
        projectId: k.projects[p].id,
      );
      left -= h;
    }
  }
  return k.id!;
}

void main() {
  Future<void> show(WidgetTester tester, Widget Function(int) screen) async {
    final db = openTestDatabase();
    final id = (await tester.runAsync(() => _seed(db)))!;
    await tester.pumpWidget(
      ProviderScope(overrides: _overrides(db), child: shotApp(screen(id))),
    );
    await settleFrames(tester);
    await snap(tester);
  }

  screenshot(
    'contract',
    (tester) => show(
      tester,
      (_) => const ContractScreen(client: 'Darkzel Solutions Ltd'),
    ),
  );
  screenshot(
    'contract-time',
    (tester) => show(tester, (_) => const TimeScreen()),
  );
  screenshot(
    'contract-invoice',
    (tester) => show(
      tester,
      (id) => ContractInvoiceScreen(contractId: id, month: YearMonth(2026, 11)),
    ),
  );
}
