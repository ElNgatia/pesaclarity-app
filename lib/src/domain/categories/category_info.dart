import '../enums.dart';

/// A category as the screens see it: the fields of the stored row, and
/// nothing of how it is stored. Immutable.
class CategoryInfo {
  const CategoryInfo({
    required this.id,
    required this.name,
    required this.type,
    required this.isDailySpending,
    this.key,
    this.shareUid,
    this.parentId,
  });

  final int id;

  /// Stable key of a seeded category, shared with the categoriser's labels.
  /// Null for categories the user made.
  final String? key;
  final String name;
  final CategoryType type;

  /// Counts towards the day-to-day budget behind safe-to-spend.
  final bool isDailySpending;

  /// Its stable id in a shared space (decision 0031).
  final String? shareUid;

  /// The category this is a subcategory of, such as Transport for Uber.
  final int? parentId;

  @override
  bool operator ==(Object other) =>
      other is CategoryInfo &&
      other.id == id &&
      other.key == key &&
      other.name == name &&
      other.type == type &&
      other.isDailySpending == isDailySpending &&
      other.shareUid == shareUid &&
      other.parentId == parentId;

  @override
  int get hashCode =>
      Object.hash(id, key, name, type, isDailySpending, shareUid, parentId);
}
