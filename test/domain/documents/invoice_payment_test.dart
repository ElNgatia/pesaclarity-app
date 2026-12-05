import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/domain/documents/invoice_payment.dart';
import 'package:pesaclarity/src/domain/time/calendar.dart';

/// The owner-approved sample: INV-0012, USD 4,185.94 after withholding, a
/// bank on the way kept USD 25, KES 531,768 landed, CBK 129.00.
FxBreakdown _sample({FxRate? reference = const FxRate(129000000)}) =>
    FxBreakdown.of(
      invoiceCurrency: 'USD',
      receivedCurrency: 'KES',
      invoicedMinor: 418594,
      arrivedMinor: 416094,
      receivedMinor: 53176800,
      reference: reference,
    );

OpenInvoice _open(
  int id,
  int leftMinor, {
  String client = 'Darkzel Ltd',
  String currency = 'USD',
  int? payTo = 1,
  CalendarDate? issued,
}) => OpenInvoice(
  id: id,
  number: 'INV-00$id',
  client: client,
  currency: currency,
  leftMinor: leftMinor,
  issuedOn: issued ?? CalendarDate(2026, 12, 1),
  payToAccountId: payTo,
);

int? _at129(int minor, String from, String to) => from == 'USD' && to == 'KES'
    ? convertAtRate(minor, from: from, to: to, rate: const FxRate(129000000))
    : null;

void main() {
  group('FxBreakdown, the mockup figures', () {
    test('the bank rate is worked out from what landed: 127.80', () {
      final b = _sample();
      expect(b.bankRate.shown, '127.80');
      expect(b.bankRate.micros, 127799968);
      expect(b.reference.shown, '129.00');
    });

    test('lost to the rate is KES 4,993 and to fees KES 3,225', () {
      final b = _sample();
      expect(b.lostToRateMinor, 499326);
      expect(roundToWhole(b.lostToRateMinor, 'KES'), 499300);
      expect(b.lostToFeesMinor, 322500);
      expect(roundToWhole(b.lostToFeesMinor, 'KES'), 322500);
    });

    test('received plus the bank costs is the invoice at the reference', () {
      final b = _sample();
      expect(b.referenceMinor, 53998626);
      expect(b.receivedMinor + b.bankCostsMinor, b.referenceMinor);
    });

    test('lost to the rate is arrived × (reference − bank rate)', () {
      final b = _sample();
      final viaRates =
          convertAtRate(416094, from: 'USD', to: 'KES', rate: b.reference) -
          convertAtRate(416094, from: 'USD', to: 'KES', rate: b.bankRate);
      expect((viaRates - b.lostToRateMinor).abs(), lessThanOrEqualTo(1));
    });

    test('nothing kept on the way: arrived is what was invoiced', () {
      final b = FxBreakdown.of(
        invoiceCurrency: 'USD',
        receivedCurrency: 'KES',
        invoicedMinor: 418594,
        arrivedMinor: 418594,
        receivedMinor: 53176800,
        reference: const FxRate(129000000),
      );
      expect(b.lostToFeesMinor, 0);
      expect(b.bankRate.shown, '127.04');
    });

    test('with no reference rate, the bank rate stands in for it', () {
      final b = _sample(reference: null);
      expect(b.reference, b.bankRate);
      expect(b.lostToRateMinor.abs(), lessThanOrEqualTo(1));
    });

    test('into an account in the same currency nothing is changed', () {
      final b = FxBreakdown.of(
        invoiceCurrency: 'USD',
        receivedCurrency: 'USD',
        invoicedMinor: 418594,
        arrivedMinor: 416094,
        receivedMinor: 416094,
        reference: const FxRate(129000000),
      );
      expect(b.converted, isFalse);
      expect(b.lostToRateMinor, 0);
      expect(b.lostToFeesMinor, 2500);
      expect(b.referenceMinor, 418594);
    });
  });

  group('FxRate', () {
    test('reads and shows with fixed precision, half up', () {
      expect(FxRate.tryParse('129')!.micros, 129000000);
      expect(FxRate.tryParse('127.8034')!.micros, 127803400);
      expect(FxRate.tryParse('1,290.5')!.micros, 1290500000);
      expect(FxRate.tryParse('0'), isNull);
      expect(FxRate.tryParse('12.1234567'), isNull);
      expect(FxRate.tryParse('abc'), isNull);
      expect(const FxRate(127805000).shown, '127.81');
      expect(const FxRate(127804999).shown, '127.80');
      expect(const FxRate(129000000).editable, '129');
      expect(const FxRate(127803400).editable, '127.8034');
      expect(FxRate.fromDouble(1 / 0.0077519379844961)!.shown, '129.00');
      expect(FxRate.fromDouble(0), isNull);
    });

    test('converts half up, in each currency\'s minor units', () {
      const r = FxRate(500000); // 0.5
      expect(convertAtRate(1, from: 'KES', to: 'USD', rate: r), 1);
      expect(convertAtRate(3, from: 'KES', to: 'USD', rate: r), 2);
      expect(convertAtRate(-3, from: 'KES', to: 'USD', rate: r), -2);
      // JPY has no minor units: USD 1.00 at 150 is JPY 150.
      expect(
        convertAtRate(
          100,
          from: 'USD',
          to: 'JPY',
          rate: const FxRate(150000000),
        ),
        150,
      );
    });

    test('rounds to whole units half up', () {
      expect(roundToWhole(499350, 'KES'), 499400);
      expect(roundToWhole(499349, 'KES'), 499300);
      expect(roundToWhole(-499350, 'KES'), -499400);
    });
  });

  group('suggestInvoices', () {
    final money = MoneyIn(
      accountId: 1,
      amountMinor: 53176800,
      currency: 'KES',
      on: CalendarDate(2026, 12, 17),
      payer: 'DARKZEL LTD',
    );

    test('finds the invoice a foreign payment is for after converting', () {
      final found = suggestInvoices(money, [
        _open(12, 418594),
        _open(13, 900000),
      ], toCurrency: _at129);
      expect(found.map((s) => s.map((i) => i.id).toList()), [
        [12],
      ]);
    });

    test('into the pay-to account ranks first, then the client named', () {
      final found = suggestInvoices(money, [
        _open(20, 418594, client: 'Other Co'),
        _open(21, 418594, payTo: 2),
        _open(22, 418594),
      ], toCurrency: _at129);
      expect(found.first.single.id, 22);
      expect(found[1].single.id, 20);
      expect(found[2].single.id, 21);
    });

    test('one payment covering two of a client\'s invoices', () {
      final found = suggestInvoices(money, [
        _open(30, 200000),
        _open(31, 218594),
      ], toCurrency: _at129);
      expect(found.single.map((i) => i.id), [30, 31]);
    });

    test('leaves out invoices issued later, too far off, or with no rate', () {
      expect(
        suggestInvoices(money, [
          _open(40, 418594, issued: CalendarDate(2026, 12, 18)),
          _open(41, 300000),
          _open(42, 418594, currency: 'EUR'),
        ], toCurrency: _at129),
        isEmpty,
      );
    });

    test('in the same currency it compares as is', () {
      final usd = MoneyIn(
        accountId: 3,
        amountMinor: 416094,
        currency: 'USD',
        on: CalendarDate(2026, 12, 17),
      );
      expect(
        suggestInvoices(usd, [
          _open(50, 418594),
        ], toCurrency: (_, _, _) => null).single.single.id,
        50,
      );
    });
  });

  test('splitInProportion keeps the total', () {
    expect(splitInProportion(1000, [1, 1, 1]), [333, 333, 334]);
    expect(splitInProportion(53176800, [200000, 218594]), [25407340, 27769460]);
    expect(splitInProportion(5, [0, 0]), [5, 0]);
    expect(splitInProportion(5, const []), isEmpty);
  });

  group('YearBankCosts', () {
    InvoicePayment pay(int year, FxBreakdown b) => InvoicePayment(
      invoiceId: 1,
      paidOn: CalendarDate(year, 6, 1),
      appliedMinor: b.invoicedMinor,
      breakdown: b,
    );

    test('adds this year\'s converted payments only', () {
      final costs = YearBankCosts.of([
        pay(2026, _sample()),
        pay(2026, _sample()),
        pay(2025, _sample()),
      ], 2026);
      expect(costs.lostToRateMinor, 998652);
      expect(costs.foreignMinor, 107997252);
      // 0.92% of foreign income: not enough to suggest a USD account.
      expect(costs.meaningful, isFalse);
    });

    test('over 1% of foreign income is meaningful', () {
      final b = FxBreakdown.of(
        invoiceCurrency: 'USD',
        receivedCurrency: 'KES',
        invoicedMinor: 100000,
        arrivedMinor: 100000,
        receivedMinor: 12700000,
        reference: const FxRate(129000000),
      );
      expect(YearBankCosts.of([pay(2026, b)], 2026).meaningful, isTrue);
      expect(
        const YearBankCosts(lostToRateMinor: 0, foreignMinor: 0).meaningful,
        isFalse,
      );
    });
  });
}
