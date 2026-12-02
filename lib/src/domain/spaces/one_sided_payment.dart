/// What kind of linked pair a one-sided payment is half of.
enum OneSidedKind {
  /// A payment switched to the business: Personal keeps a balance record.
  switched,

  /// Pay yourself on the owner's line.
  pay,

  /// Put money in on the owner's line.
  putIn,

  /// A correction of the business's part of the line.
  part,
}

/// One payment on one side only.
class OneSidedPayment {
  const OneSidedPayment({
    required this.link,
    required this.kind,
    required this.at,
    required this.amountMinor,
    required this.inflow,
    required this.currency,
    required this.lineAccountId,
    this.feeMinor = 0,
    this.code,
    this.name,
    this.categoryName,
    this.categoryKey,
  });

  /// The link both sides share.
  final String link;
  final OneSidedKind kind;
  final DateTime at;
  final int amountMinor;

  /// Whether it is money in to the business.
  final bool inflow;
  final String currency;
  final int feeMinor;

  /// Personal's account the money is on.
  final int lineAccountId;

  /// The M-Pesa code or bank reference.
  final String? code;

  /// Who with, and what it was filed under, where the side that is left
  /// knows (the business's side does; Personal's balance record does not).
  final String? name;
  final String? categoryName;
  final String? categoryKey;

  /// Money in to the business, less money out: what Personal holds for it
  /// through this payment.
  int get signedMinor => inflow ? amountMinor : -amountMinor;
}
