import '../enums.dart';

/// An account as the screens show and edit it: the fields of the stored
/// row they read, and nothing of how it is stored. Immutable.
class AccountInfo {
  const AccountInfo({
    required this.id,
    required this.name,
    required this.type,
    required this.currency,
    required this.openingBalanceMinor,
    required this.openingDate,
    this.institutionId,
    this.reference,
    this.product,
    this.hidden = false,
    this.countsOnHand,
    this.linkedAccountId,
    this.openingKnown = true,
  });

  final int id;
  final String name;
  final AccountType type;
  final String currency;

  /// 0 when nobody knows it ([openingKnown] false): never shown as 0.
  final int openingBalanceMinor;
  final DateTime openingDate;

  /// Whether anyone knows its opening balance: false for a bank made from
  /// its first message whose balance the person has not set.
  final bool openingKnown;

  /// The institution whose messages feed it, such as `mpesa`; null for an
  /// account added by hand.
  final String? institutionId;

  /// The account number its messages print, usually masked.
  final String? reference;

  /// The savings product it is, such as `chumz`; null for other accounts.
  final String? product;

  /// Left out of account lists; it still counts in totals.
  final bool hidden;

  /// Whether it counts in On hand, as the person set it; null follows its
  /// type.
  final bool? countsOnHand;

  /// For an account kept for money between spaces: the account in the
  /// other space it is held on; null otherwise.
  final int? linkedAccountId;

  /// This account under another [name], such as its M-Pesa line's.
  AccountInfo copyWith({String? name}) => AccountInfo(
    id: id,
    name: name ?? this.name,
    type: type,
    currency: currency,
    openingBalanceMinor: openingBalanceMinor,
    openingDate: openingDate,
    institutionId: institutionId,
    reference: reference,
    product: product,
    hidden: hidden,
    countsOnHand: countsOnHand,
    linkedAccountId: linkedAccountId,
    openingKnown: openingKnown,
  );

  @override
  bool operator ==(Object other) =>
      other is AccountInfo &&
      other.id == id &&
      other.name == name &&
      other.type == type &&
      other.openingKnown == openingKnown &&
      other.currency == currency &&
      other.openingBalanceMinor == openingBalanceMinor &&
      other.openingDate == openingDate &&
      other.institutionId == institutionId &&
      other.reference == reference &&
      other.product == product &&
      other.hidden == hidden &&
      other.countsOnHand == countsOnHand &&
      other.linkedAccountId == linkedAccountId;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    type,
    currency,
    openingBalanceMinor,
    openingDate,
    institutionId,
    reference,
    product,
    hidden,
    countsOnHand,
    linkedAccountId,
  );
}
