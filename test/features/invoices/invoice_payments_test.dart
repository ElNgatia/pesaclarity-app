import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/money/exchange_rates.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/currency/currency_service.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/tax_repository.dart';
import 'package:pesaclarity/src/domain/documents/invoice.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_payments.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_providers.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../../domain/fixtures.dart';
import '../../helpers/test_app.dart';

const _space = Space(
  id: 'consult',
  name: 'Amina Consulting',
  kind: SpaceKind.business,
);

void main() {
  late AppDatabase db;
  late ProviderContainer c;
  late int bank;
  final now = eat(2026, 12, 18, 9);

  setUp(() async {
    db = openTestDatabase();
    c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        clockProvider.overrideWithValue(() => now),
        activeSpaceProvider.overrideWithValue(_space),
        // CBK: one US dollar is KES 129.00.
        currencyConverterProvider.overrideWithValue(
          const CurrencyConverter(base: 'KES', ownRates: {'USD': 1 / 129}),
        ),
      ],
    );
    addTearDown(c.dispose);
    bank = await db
        .into(db.accounts)
        .insert(
          AccountsCompanion.insert(
            name: 'Equity',
            type: AccountType.bank,
            openingDate: eat(2026, 1, 1, 0),
            reference: const Value('0100000002290'),
          ),
        );
  });

  /// A USD invoice to Darkzel: [feesMinor] with 5% withheld, paid into
  /// the bank.
  Future<int> invoice(int feesMinor, {String client = 'Darkzel Ltd'}) {
    final withheld = (feesMinor * 500 + 5000) ~/ 10000;
    return c
        .read(invoicesControllerProvider)
        .create(
          feesInvoice(
            client: client,
            issuedOn: CalendarDate(2026, 12, 1),
            dueDays: 30,
            currency: 'USD',
            withholdingRate: 500,
            withheldMinor: withheld,
            payToAccountId: bank,
            lines: [
              InvoiceLine(
                kind: InvoiceLineKind.fees,
                name: 'Data platform',
                amountMinor: feesMinor,
              ),
            ],
          ),
        );
  }

  Future<int> moneyIn(int amountMinor, {String payer = 'DARKZEL LTD'}) => db
      .into(db.transactions)
      .insert(
        TransactionsCompanion.insert(
          accountId: bank,
          occurredAt: eat(2026, 12, 17, 11),
          amountMinor: amountMinor,
          direction: TransactionDirection.inflow,
          kind: const Value(TransactionKind.received),
          source: TransactionSource.sms,
          counterpartyName: Value(payer),
        ),
      );

  /// Reads [p], kept alive for the rest of the test.
  Future<T> keep<T>(ProviderListenable<Future<T>> p) {
    final sub = c.listen(p, (_, _) {});
    addTearDown(sub.close);
    return sub.read();
  }

  /// Invoice [id] once the ledger's changes have been read.
  Future<InvoiceView> view(int id) async {
    await pumpEventQueue();
    final sub = c.listen(invoicesProvider.future, (_, _) {});
    addTearDown(sub.close);
    return (await sub.read()).singleWhere((v) => v.invoice.id == id);
  }

  test('suggests the invoice, then records the mockup payment', () async {
    final id = await invoice(440625);
    expect((await view(id)).invoice.totals.toPayMinor, 418594);
    final tx = await moneyIn(53176800);

    final found = await keep(invoiceSuggestionsProvider(tx).future);
    expect(found.first.single.invoice.id, id);

    final plan = await c.read(
      paymentPlanProvider(paymentKey([id], transactionId: tx)).future,
    );
    expect(plan.reference!.shown, '129.00');
    await c
        .read(invoicePaymentsControllerProvider)
        .record(
          plan,
          appliedMinor: 418594,
          arrivedMinor: 416094,
          reference: plan.reference,
          bankCharge: true,
        );

    final paid = await view(id);
    expect(paid.status, InvoiceStatus.paid);
    expect(paid.paidOn, CalendarDate(2026, 12, 17));
    final b = paid.payments.single.breakdown;
    expect(b.receivedMinor, 53176800);
    expect(b.bankRate.shown, '127.80');
    expect(roundToWhole(b.lostToRateMinor, 'KES'), 499300);
    expect(roundToWhole(b.lostToFeesMinor, 'KES'), 322500);
    expect(paid.payments.single.bankCharge, isTrue);

    // Taken: no longer suggested, and nothing is owed.
    expect(await keep(invoiceSuggestionsProvider(tx).future), isEmpty);
    expect(c.read(owedTotalsProvider)!.waitingMinor, 0);
    final year = await keep(yearBankCostsProvider.future);
    expect(year.lostToRateMinor, 499326);
    // The 5% withheld is tax paid, in KES at the CBK rate.
    final withheld = await c.read(taxRepositoryProvider).withheld();
    expect(withheld.single.amountMinor, 2841999);
    // The certificate is now awaited, until it is marked received.
    expect(paid.certificate, CertificateStatus.waiting);
    expect(c.read(missingCertificatesProvider), 1);
    await c
        .read(invoicePaymentsControllerProvider)
        .setCertificate(paid, received: true);
    expect((await view(id)).certificate, CertificateStatus.received);
    expect(c.read(missingCertificatesProvider), 0);
  });

  test('a part payment leaves the invoice part paid', () async {
    final id = await invoice(440625);
    final plan = await keep(paymentPlanProvider(paymentKey([id])).future);
    await c
        .read(invoicePaymentsControllerProvider)
        .record(
          plan,
          appliedMinor: 200000,
          arrivedMinor: 200000,
          receivedMinor: 200000,
          reference: null,
          bankCharge: false,
        );
    final v = await view(id);
    expect(v.status, InvoiceStatus.partPaid);
    expect(v.leftMinor, 218594);
    expect(v.paidOn, isNull);
    // Nothing withheld is booked until it is paid in full.
    expect(await c.read(taxRepositoryProvider).withheld(), isEmpty);
  });

  test('one payment covering two invoices', () async {
    final a = await invoice(210526);
    final b = await invoice(230000);
    final left = (await view(a)).leftMinor + (await view(b)).leftMinor;
    final tx = await moneyIn(
      convertAtRate(
        left,
        from: 'USD',
        to: 'KES',
        rate: const FxRate(127800000),
      ),
    );
    final found = await keep(invoiceSuggestionsProvider(tx).future);
    expect(found.first.map((v) => v.invoice.id), [a, b]);
    final plan = await c.read(
      paymentPlanProvider(paymentKey([a, b], transactionId: tx)).future,
    );
    await c
        .read(invoicePaymentsControllerProvider)
        .record(
          plan,
          appliedMinor: plan.leftMinor,
          arrivedMinor: plan.leftMinor,
          reference: plan.reference,
          bankCharge: false,
        );
    for (final id in [a, b]) {
      expect((await view(id)).status, InvoiceStatus.paid);
    }
    final payments = [...(await view(a)).payments, ...(await view(b)).payments];
    expect(
      payments.fold(0, (sum, p) => sum + p.breakdown.receivedMinor),
      plan.money!.record.amountMinor,
    );
  });
}
