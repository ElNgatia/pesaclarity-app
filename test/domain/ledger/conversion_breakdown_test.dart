// Dollars held and changed later are costed as an invoice paid in dollars
// is: worth at the reference rate the day they landed, the bank's rate
// below it as a bank charge, and fees apart. Synthetic data only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/cross_currency_transfers.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';

import '../fixtures.dart';

/// USD 1,000.00 out of a dollar account, with a USD 5.00 fee.
LedgerEntry _out({int fee = 500}) => LedgerEntry(
  id: 1,
  accountId: 1,
  occurredAt: eat(2026, 3, 2, 9),
  amountMinor: 100000,
  direction: TransactionDirection.outflow,
  kind: TransactionKind.bank,
  currency: 'USD',
  feeMinor: fee,
  transferPairId: 2,
);

/// KES 127,800.00 in, weeks later.
final _into = LedgerEntry(
  id: 2,
  accountId: 2,
  occurredAt: eat(2026, 4, 20, 10),
  amountMinor: 12780000,
  direction: TransactionDirection.inflow,
  kind: TransactionKind.bank,
  currency: 'KES',
  transferPairId: 1,
);

DayRate _rate(double rate, {bool approximate = false}) =>
    (from, to, at) => from == 'USD' && to == 'KES'
    ? DayRateQuote(rate, approximate: approximate)
    : null;

void main() {
  test('reads a later conversion like an invoice payment', () {
    final b = conversionBreakdown(_out(), _into, _rate(129))!;
    final invoice = FxBreakdown.of(
      invoiceCurrency: 'USD',
      receivedCurrency: 'KES',
      invoicedMinor: 100500,
      arrivedMinor: 100000,
      receivedMinor: 12780000,
      reference: FxRate.fromDouble(129),
    );
    expect(b.reference, invoice.reference);
    expect(b.bankRate.shown, '127.80');
    // KES 129,000 at the CBK rate less the KES 127,800 that landed.
    expect(b.lostToRateMinor, 120000);
    expect(b.lostToFeesMinor, 64500);
    expect(b.referenceMinor, 12964500);
    expect(b.referenceMinor, b.receivedMinor + b.bankCostsMinor);
    expect(b.lostToRateMinor, invoice.lostToRateMinor);
    expect(b.lostToFeesMinor, invoice.lostToFeesMinor);
  });

  test('uses the rate of the day the money landed', () {
    DayRateQuote? onLanding(String from, String to, DateTime at) =>
        at == _into.occurredAt ? const DayRateQuote(128) : null;
    expect(
      conversionBreakdown(_out(fee: 0), _into, onLanding)!.lostToRateMinor,
      20000,
    );
  });

  test('no cost without a real rate for that day, or a pair', () {
    expect(
      conversionBreakdown(_out(), _into, _rate(129, approximate: true)),
      isNull,
    );
    expect(conversionBreakdown(_out(), _into, (_, _, _) => null), isNull);
    expect(
      conversionBreakdown(
        _out(),
        _into.copyWith(transferPairId: 9),
        _rate(129),
      ),
      isNull,
    );
  });
}
