import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/data/repositories/invoices_repository.dart';
import 'package:pesaclarity/src/domain/documents/invoice.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';
import 'package:pesaclarity/src/features/invoices/application/invoice_providers.dart';

InvoiceView _view(int id, String currency, int minor, InvoiceStatus status) =>
    InvoiceView(
      StoredInvoice(
        id: id,
        number: 'INV-$id',
        client: 'Client $id',
        issuedOn: CalendarDate(2026, 11, 1),
        billBy: BillBy.items,
        hoursDetail: HoursDetail.total,
        timesheet: false,
        withholding: Withholding.none,
        totals: InvoiceTotals(
          feesMinor: minor,
          feesShownMinor: minor,
          costsMinor: 0,
          discountMinor: 0,
          vatMinor: 0,
          withheldMinor: 0,
        ),
        currency: currency,
        lines: const [],
      ),
      paidMinor: 0,
      status: status,
    );

void main() {
  // A made-up rate: 1 USD is 130 KES.
  int? toBase(int minor, String cur) => cur == 'USD' ? minor * 130 : null;

  test('foreign invoices count, at today\'s rate, and in their own', () {
    final owed = owedTotals(
      [
        _view(1, 'KES', 1000000, InvoiceStatus.unpaid),
        _view(2, 'USD', 50000, InvoiceStatus.overdue),
        _view(3, 'USD', 20000, InvoiceStatus.unpaid),
        _view(4, 'USD', 99900, InvoiceStatus.paid),
      ],
      base: 'KES',
      toBase: toBase,
    );
    expect(owed.waitingMinor, 1000000 + 70000 * 130);
    expect(owed.overdueMinor, 50000 * 130);
    expect(owed.approx, isTrue);
    expect(owed.foreign, {'USD': (waiting: 70000, overdue: 50000)});
  });

  test('a currency with no rate shows only in its own', () {
    final owed = owedTotals(
      [
        _view(1, 'KES', 5000, InvoiceStatus.unpaid),
        _view(2, 'EUR', 3000, InvoiceStatus.unpaid),
      ],
      base: 'KES',
      toBase: toBase,
    );
    expect(owed.waitingMinor, 5000);
    expect(owed.foreign['EUR'], (waiting: 3000, overdue: 0));
  });

  test('only the base currency: exact, not approx', () {
    final owed = owedTotals(
      [_view(1, 'KES', 5000, InvoiceStatus.overdue)],
      base: 'KES',
      toBase: toBase,
    );
    expect(owed.approx, isFalse);
    expect(owed.overdueMinor, 5000);
  });
}
