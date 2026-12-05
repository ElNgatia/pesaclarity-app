// Money arriving for an invoice in US dollars, changed to shillings by the
// bank, with made-up figures (README, Screenshots): the owner-approved
// sample of INV-0012. The accessibility check reads them at large text
// too.
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/money/exchange_rates.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/currency/currency_service.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/domain/documents/invoice.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_providers.dart';
import 'package:pesaclarity/src/features/invoices/presentation/invoice_payment_screen.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

final _now = eat(2026, 12, 18, 9);

const _space = Space(
  id: 'consult',
  name: 'Amina Consulting',
  kind: SpaceKind.business,
);

List<Override> _overrides(AppDatabase db) => [
  appDatabaseProvider.overrideWithValue(db),
  clockProvider.overrideWithValue(() => _now),
  activeSpaceProvider.overrideWithValue(_space),
  currencyConverterProvider.overrideWithValue(
    const CurrencyConverter(base: 'KES', ownRates: {'USD': 1 / 129}),
  ),
];

/// INV-0012 to Darkzel: USD 4,406.25 of fees, 5% withheld, paid into
/// Equity; KES 531,768 landed on 17 Dec. Returns the invoice and the
/// money's ids.
Future<(int, int)> _seed(AppDatabase db) async {
  final c = ProviderContainer(overrides: _overrides(db));
  addTearDown(c.dispose);
  final bank = await db
      .into(db.accounts)
      .insert(
        AccountsCompanion.insert(
          name: 'Equity',
          type: AccountType.bank,
          openingDate: eat(2026, 1, 1, 0),
          reference: const Value('0100000002290'),
        ),
      );
  final id = await c
      .read(invoicesControllerProvider)
      .create(
        feesInvoice(
          client: 'Darkzel Ltd',
          issuedOn: CalendarDate(2026, 12, 1),
          dueDays: 30,
          currency: 'USD',
          withholdingRate: 500,
          withheldMinor: 22031,
          payToAccountId: bank,
          lines: const [
            InvoiceLine(
              kind: InvoiceLineKind.fees,
              name: 'Data platform, November',
              amountMinor: 440625,
            ),
          ],
        ),
      );
  final tx = await db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: bank,
          occurredAt: eat(2026, 12, 17, 11),
          amountMinor: 53176800,
          direction: TransactionDirection.inflow,
          kind: const Value(TransactionKind.received),
          source: TransactionSource.statement,
          counterpartyName: const Value('DARKZEL LTD'),
        ),
      );
  return (id, tx);
}

void main() {
  Future<void> show(
    WidgetTester tester, {
    required bool withMoney,
    Future<void> Function()? then,
  }) async {
    final db = openTestDatabase();
    final (id, tx) = (await tester.runAsync(() => _seed(db)))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(db),
        child: shotApp(
          InvoicePaymentScreen(
            invoiceIds: [id],
            transactionId: withMoney ? tx : null,
          ),
        ),
      ),
    );
    await settleFrames(tester);
    await then?.call();
    await snap(tester);
  }

  screenshot('invoice-payment', (tester) async {
    await show(
      tester,
      withMoney: true,
      then: () async {
        // A bank on the way kept USD 25.
        await tester.enterText(
          find.descendant(
            of: find.byKey(const Key('payment-arrived')),
            matching: find.byType(TextField),
          ),
          '4,160.94',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await settleFrames(tester);
      },
    );
  });
  screenshot(
    'invoice-payment-choose',
    (tester) => show(tester, withMoney: false),
  );

  testWidgets('the payment screen reproduces the approved figures', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 8000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final db = openTestDatabase();
    final (id, tx) = (await tester.runAsync(() => _seed(db)))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: _overrides(db),
        child: shotApp(
          InvoicePaymentScreen(invoiceIds: [id], transactionId: tx),
        ),
      ),
    );
    await settleFrames(tester);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('payment-arrived')),
        matching: find.byType(TextField),
      ),
      '4,160.94',
    );
    await settleFrames(tester);
    expect(find.text('KES 531,768'), findsWidgets);
    expect(find.text('USD 4,185.94'), findsWidgets);
    expect(find.text('USD 4,160.94'), findsWidgets);
    expect(find.text('127.80'), findsWidgets);
    expect(find.text('129.00'), findsWidgets);
    expect(find.text('−4,993'), findsWidgets);
    expect(find.text('−3,225'), findsWidgets);
    expect(find.text('Mark AC-INV-0001 paid'), findsWidgets);
  });
}
