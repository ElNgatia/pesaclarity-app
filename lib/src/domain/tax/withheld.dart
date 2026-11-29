/// Tax a client kept back from a payment.
class Withheld {
  const Withheld({
    required this.id,
    required this.person,
    required this.amountMinor,
    required this.currency,
    required this.at,
    this.certificate,
  });

  final int id;
  final String person;
  final int amountMinor;
  final String currency;
  final DateTime at;
  final String? certificate;
}
