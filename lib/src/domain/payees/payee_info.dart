import '../enums.dart';

/// A payee as the screens see it: the fields of the stored row, and
/// nothing of how it is stored. Immutable.
class PayeeInfo {
  const PayeeInfo({
    required this.id,
    required this.displayName,
    required this.leakType,
    required this.askPurpose,
    this.defaultCategoryId,
  });

  final int id;
  final String displayName;
  final int? defaultCategoryId;
  final LeakType leakType;

  /// Their money has meant different things, so money from them asks
  /// "What was this?" instead of taking [defaultCategoryId].
  final bool askPurpose;

  @override
  bool operator ==(Object other) =>
      other is PayeeInfo &&
      other.id == id &&
      other.displayName == displayName &&
      other.defaultCategoryId == defaultCategoryId &&
      other.leakType == leakType &&
      other.askPurpose == askPurpose;

  @override
  int get hashCode =>
      Object.hash(id, displayName, defaultCategoryId, leakType, askPurpose);
}
