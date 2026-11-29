import 'package:drift/drift.dart';

import '../../../data/database/app_database.dart';
import '../domain/support.dart';

/// The person's gifts in [db], newest first: money out to one of [payees]
/// (lower case), by the name or number the message printed.
Stream<List<Gift>> watchGifts(AppDatabase db, List<String> payees) {
  final query = db.select(db.transactions)
    ..where(
      (t) =>
          t.direction.equalsValue(TransactionDirection.outflow) &
          (t.counterpartyName.lower().isIn(payees) |
              t.counterpartyValue.lower().isIn(payees)),
    )
    ..orderBy([(t) => OrderingTerm.desc(t.occurredAt)]);
  return query.watch().map(
    (rows) => [
      for (final r in rows)
        Gift(
          id: r.id,
          at: r.occurredAt,
          amountMinor: r.amountMinor,
          code: r.receiptNo,
        ),
    ],
  );
}
