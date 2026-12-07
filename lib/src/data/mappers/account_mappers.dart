import '../../domain/accounts/account_info.dart';
import '../../domain/accounts/sacco.dart';
import '../database/app_database.dart';

/// The stored account row as the screens see it.
extension AccountToInfo on Account {
  AccountInfo toInfo() => AccountInfo(
    id: id,
    name: name,
    type: type,
    currency: currency,
    openingBalanceMinor: openingBalanceMinor ?? 0,
    openingDate: openingDate,
    institutionId: institutionId,
    reference: reference,
    product: product,
    hidden: hidden,
    countsOnHand: countsOnHand,
    linkedAccountId: linkedAccountId,
    openingKnown: openingBalanceMinor != null,
  );
}

/// The stored SACCO details row as the screens see it.
extension SaccoDetailsRowToDetails on SaccoDetailsRow {
  SaccoDetails toDetails() => SaccoDetails(
    accountId: accountId,
    paybill: paybill,
    sharesMinor: sharesMinor,
    contributionMinor: contributionMinor,
    borrowTimesTenths: borrowTimesTenths,
    loanDebtId: loanDebtId,
    checkOff: checkOff,
    checkOffDay: checkOffDay,
  );
}
