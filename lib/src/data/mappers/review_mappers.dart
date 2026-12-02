import '../../domain/review/review_item_info.dart';
import '../database/app_database.dart';

/// The stored review item row as the screens see it.
extension ReviewItemToInfo on ReviewItem {
  ReviewItemInfo toInfo() => ReviewItemInfo(
    id: id,
    institutionId: institutionId,
    sender: sender,
    receivedAt: receivedAt,
    messageHash: messageHash,
    body: body,
    reason: reason,
    resolvedAt: resolvedAt,
  );
}

/// A review item back as the row the inbox repository works on.
extension ReviewItemInfoToRow on ReviewItemInfo {
  ReviewItem toRow() => ReviewItem(
    id: id,
    institutionId: institutionId,
    sender: sender,
    receivedAt: receivedAt,
    messageHash: messageHash,
    body: body,
    reason: reason,
    resolvedAt: resolvedAt,
  );
}
