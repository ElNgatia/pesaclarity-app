import 'package:drift/drift.dart';

import '../../../data/database/app_database.dart';

/// A transaction another member added: who added and recorded it, and who
/// last changed its category.
typedef AddedByRow = ({
  int id,
  String addedBy,
  String? recordedBy,
  String? recategorised,
});

/// This member's own changes the slowest other member has not had.
Future<int> countChangesToSend(AppDatabase db, String myId) async {
  final row = await db
      .customSelect(
        'SELECT COUNT(*) AS n FROM share_changes WHERE author = ? AND '
        'from_file IS NULL AND seq > (SELECT COALESCE(MIN(sent_up_to), 0) '
        'FROM share_peers WHERE member_id != ?)',
        variables: [Variable.withString(myId), Variable.withString(myId)],
      )
      .getSingle();
  return row.read<int>('n');
}

/// The transactions with an author, again on each change to them or to
/// the share log.
Stream<List<AddedByRow>> watchAddedBy(AppDatabase db) => db
    .customSelect(
      'SELECT t.id, t.added_by, t.recorded_by, t.share_uid, '
      '(SELECT c.author FROM share_changes c WHERE c.entity = '
      "'transaction' AND c.record = t.share_uid AND c.field = 'category' "
      'ORDER BY c.hlc DESC LIMIT 1) AS recategorised '
      'FROM transactions t WHERE t.added_by IS NOT NULL',
      readsFrom: {db.transactions, db.shareChanges},
    )
    .watch()
    .map(
      (rows) => [
        for (final r in rows)
          (
            id: r.read<int>('id'),
            addedBy: r.read<String>('added_by'),
            recordedBy: r.read<String?>('recorded_by'),
            recategorised: r.read<String?>('recategorised'),
          ),
      ],
    );

/// Fires on each change to the share log or the transactions.
Stream<void> watchShareChanges(AppDatabase db) => db
    .customSelect(
      'SELECT COUNT(*) AS n FROM share_changes',
      readsFrom: {db.shareChanges, db.transactions},
    )
    .watch();

/// The id of the transaction with [shareUid], if there is one.
Future<int?> transactionIdForShareUid(AppDatabase db, String shareUid) async {
  final row = await db
      .customSelect(
        'SELECT id FROM transactions WHERE share_uid = ? LIMIT 1',
        variables: [Variable.withString(shareUid)],
      )
      .getSingleOrNull();
  return row?.read<int>('id');
}
