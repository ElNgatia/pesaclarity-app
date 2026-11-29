import 'package:drift/drift.dart';

import '../../domain/ledger/balance_check.dart';
import '../database/app_database.dart';
import 'accounts_repository.dart';
import 'app_settings_repository.dart';
import 'savings_links.dart';
import 'transactions_repository.dart';

/// Where a space's settings note that [stateSameMinuteCorrections] ran.
const sameMinuteCorrectionsKey = 'ledger.sameMinuteCorrections';

/// Gives each correction an earlier version recorded for a gap between two
/// balances printed in the same minute the later balance it was for, as
/// "It's just a correction" now records it. Such a correction had to take
/// the time of both, sorted after the later balance, and left the gap
/// open with another at the next message. One is told by that time: a
/// correction stating no balance, at the very time of two or more messages
/// on its account that print one, recorded after them. The balance it
/// takes is the later one of the gap it closes: the one gap between two of
/// those messages of its amount. It sorts after every message of that time,
/// so that must be the last of them; otherwise, or when no gap or more
/// than one is of its amount, it is left as it is. Returns how many it
/// changed.
Future<int> stateSameMinuteCorrections(AppDatabase db) async {
  final t = db.transactions;
  final corrections =
      await (db.select(t)..where(
            (t) =>
                t.kind.equalsValue(TransactionKind.correction) &
                t.source.equalsValue(TransactionSource.manual) &
                t.balanceAfterMinor.isNull(),
          ))
          .get();
  if (corrections.isEmpty) return 0;
  final openings = {
    for (final o in await DriftAccountsRepository(db).openings()) o.id: o,
  };
  final entries = await DriftTransactionsRepository(db)
      .ledgerEntries(from: DateTime.utc(1970), to: DateTime.utc(9999));
  var changed = 0;
  for (final c in corrections) {
    if (await isSavingsEntry(db, c.id)) continue;
    final account = openings[c.accountId];
    final entry = entries.where((e) => e.id == c.id).firstOrNull;
    if (account == null || entry == null) continue;
    final at =
        await (db.select(t)..where(
              (t) =>
                  t.accountId.equals(c.accountId) &
                  t.occurredAt.equals(c.occurredAt) &
                  t.id.isSmallerThanValue(c.id) &
                  t.balanceAfterMinor.isNotNull() &
                  (t.kind.isNull() |
                      t.kind.equalsValue(TransactionKind.correction).not()),
            ))
            .get();
    if (at.length < 2) continue;
    // The gap it was recorded for, as the balance check finds it without
    // the correction.
    final ids = {for (final r in at) r.id};
    final gaps = [
      for (final g in checkAccount(account, [
        for (final e in entries)
          if (e.accountId == c.accountId && e.id != c.id) e,
      ]).gaps)
        if (ids.contains(g.from.id) &&
            ids.contains(g.to.id) &&
            g.gapMinor == entry.signedMinor)
          g,
    ];
    if (gaps.length != 1) continue;
    final later = at.singleWhere((r) => r.id == gaps.single.to.id);
    if (at.any((r) => r.id > later.id)) continue;
    await (db.update(t)..where((t) => t.id.equals(c.id))).write(
      TransactionsCompanion(balanceAfterMinor: Value(later.balanceAfterMinor)),
    );
    changed++;
  }
  return changed;
}

/// Runs [stateSameMinuteCorrections] once per space.
Future<int?> stateSameMinuteCorrectionsOnce(AppDatabase db) async {
  final settings = DriftAppSettingsRepository(db);
  if (await settings.readJson(sameMinuteCorrectionsKey) != null) return null;
  final changed = await stateSameMinuteCorrections(db);
  await settings.writeJson(sameMinuteCorrectionsKey, {'done': true});
  return changed;
}
