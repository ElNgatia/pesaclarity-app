// The year's bank costs count later conversions of money held in another
// currency, once each. Synthetic data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

FxBreakdown _fx(int arrivedCents, int receivedMinor, {int feeCents = 0}) =>
    FxBreakdown.of(
      invoiceCurrency: 'USD',
      receivedCurrency: 'KES',
      invoicedMinor: arrivedCents + feeCents,
      arrivedMinor: arrivedCents,
      receivedMinor: receivedMinor,
      reference: FxRate.fromDouble(129),
    );

void main() {
  final payment = InvoicePayment(
    invoiceId: 1,
    transactionId: 10,
    paidOn: CalendarDate(2026, 3, 1),
    appliedMinor: 100000,
    // USD 1,000 landed as KES 127,800: KES 1,200 to the rate.
    breakdown: _fx(100000, 12780000),
  );

  test('adds the rate gap and fees of a later conversion', () {
    final year = YearBankCosts.of(
      [payment],
      2026,
      conversions: [
        (
          transactionId: 20,
          on: CalendarDate(2026, 5, 4),
          // USD 500 changed into KES 64,000 with a USD 2 fee.
          fx: _fx(50000, 6400000, feeCents: 200),
        ),
      ],
    );
    expect(year.lostToRateMinor, 120000 + 50000);
    expect(year.lostToFeesMinor, 25800);
    expect(year.foreignMinor, 12900000 + 6475800);
  });

  test('a conversion a payment already records counts once', () {
    final year = YearBankCosts.of(
      [payment],
      2026,
      conversions: [
        (
          transactionId: 10,
          on: CalendarDate(2026, 3, 1),
          fx: _fx(100000, 12780000),
        ),
        (
          transactionId: 30,
          on: CalendarDate(2025, 12, 30),
          fx: _fx(100000, 12000000),
        ),
      ],
    );
    expect(year.lostToRateMinor, 120000);
    expect(year.foreignMinor, 12900000);
  });
}
