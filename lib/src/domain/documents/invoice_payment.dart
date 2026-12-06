import '../../core/money/money.dart';
import '../time/calendar.dart';

/// An exchange rate as a fixed-point decimal: how many units of one
/// currency one unit of another buys, in millionths ([micros]), so it is
/// stored and worked with as an integer.
class FxRate implements Comparable<FxRate> {
  const FxRate(this.micros);

  /// [value] to six places, half up; null for no rate or one not above 0.
  static FxRate? fromDouble(double? value) {
    if (value == null || !value.isFinite || value <= 0) return null;
    return FxRate((value * scale + 0.5).floor());
  }

  /// Reads `129`, `129.5` or `127.8034` (up to six places); null when it
  /// is not a rate above 0.
  static FxRate? tryParse(String text) {
    final match = RegExp(r'^(\d+)(?:\.(\d{0,6}))?$')
        .firstMatch(text.trim().replaceAll(',', ''));
    if (match == null) return null;
    final whole = int.parse(match[1]!);
    final fraction = (match[2] ?? '').padRight(6, '0');
    final micros = whole * scale + int.parse(fraction);
    return micros > 0 ? FxRate(micros) : null;
  }

  /// Six decimal places.
  static const scale = 1000000;

  final int micros;

  /// Its value to two places, half up, as people read a bank's rate:
  /// `127.80`.
  String get shown {
    final hundredths = _divHalfUp(micros, scale ~/ 100);
    final cents = (hundredths % 100).toString().padLeft(2, '0');
    return '${hundredths ~/ 100}.$cents';
  }

  /// To six places with trailing zeros dropped, to edit: `129` or
  /// `127.8034`.
  String get editable {
    final whole = micros ~/ scale;
    final rest = (micros % scale).toString().padLeft(6, '0');
    final trimmed = rest.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.isEmpty ? '$whole' : '$whole.$trimmed';
  }

  @override
  int compareTo(FxRate other) => micros.compareTo(other.micros);

  @override
  bool operator ==(Object other) => other is FxRate && other.micros == micros;

  @override
  int get hashCode => micros.hashCode;

  @override
  String toString() => editable;
}

/// [a] ÷ [b] rounded half up, for [a] ≥ 0 and [b] > 0.
int _divHalfUp(int a, int b) => (2 * a + b) ~/ (2 * b);

int _pow10(int n) {
  var v = 1;
  for (var i = 0; i < n; i++) {
    v *= 10;
  }
  return v;
}

/// [minor] units of [from] in minor units of [to] at [rate] (one [from]
/// buys [rate] of [to]), half up.
int convertAtRate(
  int minor, {
  required String from,
  required String to,
  required FxRate rate,
}) {
  final sign = minor < 0 ? -1 : 1;
  return sign *
      _divHalfUp(
        minor.abs() * rate.micros * _pow10(minorUnitDigits(to)),
        FxRate.scale * _pow10(minorUnitDigits(from)),
      );
}

/// The rate at which [paidMinor] of [paid] became [gotMinor] of [got]:
/// how much of [got] one [paid] bought. Null when nothing was paid.
FxRate? rateOf({
  required int paidMinor,
  required String paid,
  required int gotMinor,
  required String got,
}) {
  if (paidMinor <= 0 || gotMinor <= 0) return null;
  return FxRate(
    _divHalfUp(
      gotMinor * FxRate.scale * _pow10(minorUnitDigits(paid)),
      paidMinor * _pow10(minorUnitDigits(got)),
    ),
  );
}

/// What a payment in a foreign currency cost on its way, in the currency
/// it landed in.
///
/// The client was invoiced [invoicedMinor] (after withholding); a bank on
/// the way may keep some, so [arrivedMinor] reached the person's bank; the
/// bank changed that into [receivedMinor] at its own [bankRate]. The
/// [reference] rate (the central bank's that day) says what it was worth.
class FxBreakdown {
  const FxBreakdown({
    required this.invoiceCurrency,
    required this.receivedCurrency,
    required this.invoicedMinor,
    required this.arrivedMinor,
    required this.receivedMinor,
    required this.bankRate,
    required this.reference,
  });

  /// Works out the bank's rate from what landed. With no [reference] the
  /// bank's rate stands in for it, so nothing reads as lost to the rate.
  /// Paid into an account in the invoice's own currency, nothing was
  /// changed: both rates are 1.
  factory FxBreakdown.of({
    required String invoiceCurrency,
    required String receivedCurrency,
    required int invoicedMinor,
    required int arrivedMinor,
    required int receivedMinor,
    FxRate? reference,
  }) {
    const one = FxRate(FxRate.scale);
    final same = invoiceCurrency == receivedCurrency;
    final bank = same
        ? one
        : rateOf(
                paidMinor: arrivedMinor,
                paid: invoiceCurrency,
                gotMinor: receivedMinor,
                got: receivedCurrency,
              ) ??
              reference ??
              one;
    return FxBreakdown(
      invoiceCurrency: invoiceCurrency,
      receivedCurrency: receivedCurrency,
      invoicedMinor: invoicedMinor,
      arrivedMinor: arrivedMinor,
      receivedMinor: receivedMinor,
      bankRate: bank,
      reference: same ? one : reference ?? bank,
    );
  }

  final String invoiceCurrency;
  final String receivedCurrency;
  final int invoicedMinor;
  final int arrivedMinor;
  final int receivedMinor;
  final FxRate bankRate;
  final FxRate reference;

  /// Whether the money was changed into another currency.
  bool get converted => invoiceCurrency != receivedCurrency;

  int _atReference(int minor) => convertAtRate(
    minor,
    from: invoiceCurrency,
    to: receivedCurrency,
    rate: reference,
  );

  /// What arrived, at the reference rate, less what was received: the
  /// bank's rate below the reference. It is what arrived times (reference
  /// − bank rate), taken from what landed so nothing is lost to rounding.
  int get lostToRateMinor =>
      converted ? _atReference(arrivedMinor) - receivedMinor : 0;

  /// What banks on the way kept, at the reference rate.
  int get lostToFeesMinor => _atReference(invoicedMinor - arrivedMinor);

  /// Both: the bank costs of this payment.
  int get bankCostsMinor => lostToRateMinor + lostToFeesMinor;

  /// What was invoiced, at the reference rate: the figure tax starts
  /// from. It is [receivedMinor] plus [bankCostsMinor].
  int get referenceMinor => _atReference(invoicedMinor);
}

/// One payment as kept: part of an invoice paid, with what it cost to
/// arrive.
class InvoicePayment {
  const InvoicePayment({
    required this.invoiceId,
    required this.paidOn,
    required this.appliedMinor,
    required this.breakdown,
    this.id,
    this.transactionId,
    this.onSale = false,
    this.bankCharge = false,
  });

  final int? id;
  final int invoiceId;

  /// The money in it came with; null when it is not in an account.
  final int? transactionId;
  final CalendarDate paidOn;

  /// How much of the invoice it pays, in the invoice's currency.
  final int appliedMinor;
  final FxBreakdown breakdown;

  /// Whether it was paid against the invoice's credit sale, which then
  /// counts it.
  final bool onSale;

  /// Whether the person counts the bank costs as a bank charge for tax.
  final bool bankCharge;
}

/// An invoice open to be paid, as matching reads it.
class OpenInvoice {
  const OpenInvoice({
    required this.id,
    required this.number,
    required this.client,
    required this.currency,
    required this.leftMinor,
    required this.issuedOn,
    this.payToAccountId,
  });

  final int id;
  final String number;
  final String client;
  final String currency;
  final int leftMinor;
  final CalendarDate issuedOn;
  final int? payToAccountId;
}

/// Money in, as matching reads it.
class MoneyIn {
  const MoneyIn({
    required this.accountId,
    required this.amountMinor,
    required this.currency,
    required this.on,
    this.payer,
  });

  final int accountId;
  final int amountMinor;
  final String currency;
  final CalendarDate on;
  final String? payer;
}

/// How far an amount may be from an invoice's and still be taken for it:
/// 5%, room for a bank's rate and fees on the way.
const matchTolerancePercent = 5;

/// The open invoices [money] likely pays, best first: one invoice, or
/// several of one client's together. An invoice must be issued by the
/// day it came, and what is left on it, in [money]'s currency at
/// [toCurrency] (null with no rate), must be within
/// [matchTolerancePercent] of it. Into the invoice's pay-to account
/// ranks first, then the payer named as the client, then the nearest
/// amount.
List<List<OpenInvoice>> suggestInvoices(
  MoneyIn money,
  Iterable<OpenInvoice> open, {
  required int? Function(int minor, String from, String to) toCurrency,
}) {
  // Oldest first, so several together read in the order they were sent.
  final candidates =
      [
        for (final i in open)
          if (!i.issuedOn.isAfter(money.on) && i.leftMinor > 0) i,
      ]..sort((a, b) {
        final byDay = a.issuedOn.compareTo(b.issuedOn);
        return byDay != 0 ? byDay : a.id.compareTo(b.id);
      });
  int? expected(List<OpenInvoice> set) {
    var sum = 0;
    for (final i in set) {
      final v = i.currency == money.currency
          ? i.leftMinor
          : toCurrency(i.leftMinor, i.currency, money.currency);
      if (v == null) return null;
      sum += v;
    }
    return sum;
  }

  bool near(int value) =>
      (money.amountMinor - value).abs() * 100 <= value * matchTolerancePercent;

  final sets = <List<OpenInvoice>>[
    for (final i in candidates) [i],
  ];
  final byClient = <String, List<OpenInvoice>>{};
  for (final i in candidates) {
    byClient.putIfAbsent(_firstWord(i.client), () => []).add(i);
  }
  for (final group in byClient.values) {
    if (group.length > 1) sets.add(group);
  }
  final scored = <(List<OpenInvoice>, int, int, int)>[];
  for (final set in sets) {
    final value = expected(set);
    if (value == null || !near(value)) continue;
    final account =
        set.every(
          (i) =>
              i.payToAccountId != null && i.payToAccountId == money.accountId,
        )
        ? 0
        : 1;
    final named = set.every((i) => sameClient(money.payer, i.client)) ? 0 : 1;
    scored.add((set, account, named, (money.amountMinor - value).abs()));
  }
  scored.sort((a, b) {
    if (a.$2 != b.$2) return a.$2 - b.$2;
    if (a.$3 != b.$3) return a.$3 - b.$3;
    return a.$4.compareTo(b.$4);
  });
  return [for (final s in scored) s.$1];
}

String _firstWord(String s) =>
    s.trim().toLowerCase().split(RegExp(r'\s+')).first;

/// Whether [payer] names [client]: their first words agree.
bool sameClient(String? payer, String client) =>
    payer != null && _firstWord(payer) == _firstWord(client);

/// [totalMinor] split across [weights] in proportion, half up, the
/// rounding left on the last so the parts add up to it.
List<int> splitInProportion(int totalMinor, List<int> weights) {
  final sum = weights.fold(0, (a, b) => a + b);
  if (weights.isEmpty) return const [];
  if (sum <= 0) return [totalMinor, for (var i = 1; i < weights.length; i++) 0];
  final out = <int>[];
  var given = 0;
  for (var i = 0; i < weights.length; i++) {
    final part = i == weights.length - 1
        ? totalMinor - given
        : _divHalfUp(totalMinor * weights[i], sum);
    out.add(part);
    given += part;
  }
  return out;
}

/// Money held in another currency and changed into the base later, read
/// as a foreign payment ([FxBreakdown]): [transactionId] is the money in.
typedef Conversion = ({int transactionId, CalendarDate on, FxBreakdown fx});

/// The year's bank rates: what was lost to them and to fees on the way,
/// and what the foreign money was worth at the reference rate.
class YearBankCosts {
  const YearBankCosts({
    required this.lostToRateMinor,
    required this.foreignMinor,
    this.lostToFeesMinor = 0,
  });

  /// [payments] made in [year] and changed into another currency, and
  /// [conversions] in [year] of money held and changed later. A
  /// conversion whose money in a payment already records is counted once,
  /// as the payment.
  factory YearBankCosts.of(
    Iterable<InvoicePayment> payments,
    int year, {
    Iterable<Conversion> conversions = const [],
  }) {
    var lost = 0;
    var fees = 0;
    var foreign = 0;
    final paid = <int>{};
    for (final p in payments) {
      if (p.transactionId case final id?) paid.add(id);
      if (p.paidOn.year != year || !p.breakdown.converted) continue;
      lost += p.breakdown.lostToRateMinor;
      fees += p.breakdown.lostToFeesMinor;
      foreign += p.breakdown.referenceMinor;
    }
    for (final c in conversions) {
      if (c.on.year != year || !c.fx.converted) continue;
      if (paid.contains(c.transactionId)) continue;
      lost += c.fx.lostToRateMinor;
      fees += c.fx.lostToFeesMinor;
      foreign += c.fx.referenceMinor;
    }
    return YearBankCosts(
      lostToRateMinor: lost,
      lostToFeesMinor: fees,
      foreignMinor: foreign,
    );
  }

  final int lostToRateMinor;

  /// What fees on the way kept, at the reference rate.
  final int lostToFeesMinor;
  final int foreignMinor;

  /// Whether the rates cost more than 1% of foreign income: enough to
  /// suggest an account in the client's currency.
  bool get meaningful =>
      lostToRateMinor > 0 && lostToRateMinor * 100 > foreignMinor;
}

/// Where an invoice's withholding certificate is.
enum CertificateStatus {
  waiting('Waiting'),
  received('Received');

  const CertificateStatus(this.label);

  final String label;
}

/// [minor] units of [currency] rounded half up (away from zero) to whole
/// units, still in minor units: how the payment screen shows bank costs.
int roundToWhole(int minor, String currency) {
  final unit = _pow10(minorUnitDigits(currency));
  final sign = minor < 0 ? -1 : 1;
  return sign * _divHalfUp(minor.abs(), unit) * unit;
}
