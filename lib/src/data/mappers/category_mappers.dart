import '../../domain/categories/category_info.dart';
import '../database/app_database.dart';

/// The stored category row as the screens see it.
extension CategoryToInfo on Category {
  CategoryInfo toInfo() => CategoryInfo(
    id: id,
    key: key,
    name: name,
    type: type,
    isDailySpending: isDailySpending,
    shareUid: shareUid,
    parentId: parentId,
  );
}
