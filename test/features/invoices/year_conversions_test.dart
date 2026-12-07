// A conversion counts in the year its money landed, even when the money
// left in the year before. Synthetic figures only.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/domain/enums.dart';
import 'package:pesaclarity/src/domain/ledger/cross_currency_transfers.dart';
import 'package:pesaclarity/src/domain/ledger/ledger_entry.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_payments.dart';

import '../../domain/fixtures.dart';

// One US dollar is KES 129.00 every day.
DayRateQuote? _rate(String from, String to, DateTime at) =>
    from == 'USD' && to == 'KES' ? const DayRateQuote(129) : null;

/// USD 1,000 leaving at [left] and KES 128,000 landing at [landed].
List<LedgerEntry> _conversion(int id, DateTime left, DateTime landed) => [
  entry(
    id: id,
    at: left,
    amount: 100000,
    currency: 'USD',
    accountId: 2,
    kind: TransactionKind.bank,
    transferPairId: id + 1,
  ),
  entry(
    id: id + 1,
    at: landed,
    amount: kes(128000),
    direction: TransactionDirection.inflow,
    kind: TransactionKind.bank,
    transferPairId: id,
  ),
];

/// The year's bank costs from what [yearBankCostsProvider] reads of
/// [ledger] for [year].
YearBankCosts _year(List<LedgerEntry> ledger, int year) {
  final from = conversionsReadFrom(year);
  final read = [
    for (final e in ledger)
      if (!e.occurredAt.isBefore(from) &&
          e.occurredAt.isBefore(DateTime(year + 1)))
        e,
  ];
  return YearBankCosts.of(
    const [],
    year,
    conversions: conversionsOf(read, _rate),
  );
}

void main() {
  test('money that left in December and landed in January counts in '
      'January only', () {
    final ledger = _conversion(10, eat(2026, 12, 30, 16), eat(2027, 1, 2, 10));
    expect(_year(ledger, 2026).lostToRateMinor, 0);
    expect(_year(ledger, 2027).lostToRateMinor, kes(1000));
    expect(_year(ledger, 2027).foreignMinor, kes(129000));
  });

  test('a conversion within one year counts in that year once', () {
    final ledger = [
      ..._conversion(10, eat(2026, 6, 3, 9), eat(2026, 6, 3, 9, 20)),
      ..._conversion(20, eat(2026, 12, 31, 9), eat(2026, 12, 31, 18)),
    ];
    expect(_year(ledger, 2026).lostToRateMinor, kes(2000));
    expect(_year(ledger, 2027).lostToRateMinor, 0);
  });

  test('the ledger is read from the longest transfer window before the '
      'year', () {
    expect(conversionsReadFrom(2027), DateTime(2026, 12, 29));
  });
}
