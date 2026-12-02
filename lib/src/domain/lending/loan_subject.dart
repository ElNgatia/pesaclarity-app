/// A transaction as "I lent this" and the other Lent and borrowed answers
/// see it.
class LoanSubject {
  const LoanSubject({
    required this.transactionId,
    required this.outflow,
    required this.amountMinor,
    required this.occurredAt,
    required this.currency,
    required this.person,
    required this.canLink,
  });

  final int transactionId;
  final bool outflow;
  final int amountMinor;
  final DateTime occurredAt;
  final String currency;

  /// The payee, else the name the message printed; null with neither.
  final String? person;

  /// False for an own transfer, a correction or money between spaces,
  /// which are never a loan.
  final bool canLink;
}
