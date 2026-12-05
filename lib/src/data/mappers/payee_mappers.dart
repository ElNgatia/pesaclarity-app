import '../../domain/payees/payee_info.dart';
import '../database/app_database.dart';

/// The stored payee row as the screens see it.
extension PayeeToInfo on Payee {
  PayeeInfo toInfo() => PayeeInfo(
    id: id,
    displayName: displayName,
    defaultCategoryId: defaultCategoryId,
    leakType: leakType,
    askPurpose: askPurpose,
  );
}
