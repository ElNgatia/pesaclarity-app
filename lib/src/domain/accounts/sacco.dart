/// The paybill [raw] as kept: its digits.
String? saccoPaybill(String? raw) {
  final digits = (raw ?? '').replaceAll(RegExp(r'\D'), '');
  return digits.isEmpty ? null : digits;
}

/// A SACCO's loan as the person types it.
class SaccoLoanInput {
  const SaccoLoanInput({
    required this.owedMinor,
    required this.monthlyMinor,
    this.rateBasisPoints,
    this.checkOff = true,
    this.checkOffDay,
  });

  final int owedMinor;
  final int monthlyMinor;
  final int? rateBasisPoints;

  /// Repaid by check-off from salary; otherwise by the SACCO's paybill.
  final bool checkOff;

  /// The payday the check-off is taken on, as a day of the month.
  final int? checkOffDay;
}

/// A SACCO's details beside its account: paybill, shares, contribution,
/// what it lends against and its loan.
class SaccoDetails {
  const SaccoDetails({
    required this.accountId,
    required this.sharesMinor,
    this.paybill,
    this.contributionMinor,
    this.borrowTimesTenths,
    this.loanDebtId,
    this.checkOff = false,
    this.checkOffDay,
  });

  final int accountId;

  /// Its M-Pesa paybill, digits only.
  final String? paybill;

  /// Shares: in the balance and in Saved, but they cannot be withdrawn.
  final int sharesMinor;
  final int? contributionMinor;

  /// "You can borrow up to" this many tenths of deposits; null hides it.
  final int? borrowTimesTenths;
  final int? loanDebtId;

  /// The loan is taken off by check-off from salary, on [checkOffDay].
  final bool checkOff;
  final int? checkOffDay;
}

enum SaccoActivityKind { deposit, takenOut, loanByPaybill, checkOff }

/// One line of a SACCO's recent activity.
class SaccoActivity {
  const SaccoActivity({
    required this.at,
    required this.signedMinor,
    required this.kind,
    this.from,
    this.ownTransfer = false,
  });

  final DateTime at;
  final int signedMinor;
  final SaccoActivityKind kind;

  /// The account a deposit came from.
  final String? from;
  final bool ownTransfer;
}
