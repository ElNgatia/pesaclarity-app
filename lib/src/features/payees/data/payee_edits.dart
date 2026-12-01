import 'package:drift/drift.dart' show Value;

import '../../../data/database/app_database.dart';
import '../../../data/repositories/payees_repository.dart';

/// Changes payee [payeeId]: its name, default category (null clears it)
/// and leak type.
Future<void> savePayeeDetails(
  PayeesRepository payees,
  int payeeId, {
  required String displayName,
  required int? defaultCategoryId,
  required LeakType leakType,
}) => payees.update(
  payeeId,
  displayName: displayName,
  defaultCategoryId: Value(defaultCategoryId),
  leakType: leakType,
);
