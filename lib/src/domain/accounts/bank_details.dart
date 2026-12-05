/// How a client pays into a bank account from abroad: the bank, branch,
/// SWIFT/BIC and the name on the account. Each is optional; printed on
/// invoices that pay into the account.
class BankDetails {
  const BankDetails({this.bankName, this.branch, this.swift, this.accountName});

  /// The details saved as [json]; empty for anything else.
  factory BankDetails.fromJson(Object? json) {
    if (json is! Map) return const BankDetails();
    String? read(String key) => switch (json[key]) {
      final String s when s.trim().isNotEmpty => s.trim(),
      _ => null,
    };
    return BankDetails(
      bankName: read('bankName'),
      branch: read('branch'),
      swift: read('swift'),
      accountName: read('accountName'),
    );
  }

  final String? bankName;
  final String? branch;

  /// The bank's SWIFT or BIC code, such as `EQBLKENA`.
  final String? swift;

  /// The name the account is held in.
  final String? accountName;

  bool get isEmpty => lines.isEmpty;

  Map<String, Object?> toJson() => {
    'bankName': ?bankName,
    'branch': ?branch,
    'swift': ?swift,
    'accountName': ?accountName,
  };

  /// The details as printed, a line each.
  List<String> get lines => [
    if (bankName != null || branch != null)
      [
        if (bankName case final b?) 'Bank: $b',
        if (branch case final b?) 'Branch: $b',
      ].join(' · '),
    if (swift case final s?) 'SWIFT/BIC: ${s.toUpperCase()}',
    if (accountName case final n?) 'Account name: $n',
  ];
}
