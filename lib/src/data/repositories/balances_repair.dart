import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../domain/ledger/balances.dart' show claimToleranceMinor;
import '../../domain/ledger/message_identity.dart';
import '../../domain/ledger/message_twins.dart';
import '../../domain/ledger/own_transfers.dart' show statementDateOffset;
import '../../domain/time/calendar.dart';
import '../database/app_database.dart';
import 'app_settings_repository.dart';
import 'fuliza_split_repair.dart';
import 'journal_repository.dart';
import 'message_links.dart';
import 'message_twins_store.dart';
import 'own_moves.dart';
import 'quiet_account_sides.dart';
import 'savings_links.dart';
import 'space_leak_repair.dart';
import 'stored_currency.dart';
import 'transactions_repository.dart';

/// What one [repairBalances] run changed: notices merged into M-Pesa's
/// own messages, copies removed, own transfers the rules now rule out
/// unmatched, own transfers paired, and sides written on accounts that get
/// no messages; with [repairBalancesOnce], also payments and Fuliza draws
/// put back apart.
typedef BalancesRepair = ({
  int walletCredits,
  int copies,
  int unpaired,
  int paired,
  int fulizaSplit,
  int quietSides,
});

/// Where a space's settings keep the version of [repairBalances] it ran,
/// and the readers it ran for.
const balancesRepairKey = 'ledger.balancesRepaired';

/// The version of [repairBalances]: raised when it learns something new to
/// put right. Version 2 matches own transfers by decision 0030's rules;
/// version 3 brings the savings accounts in step with every payment, so
/// money moved to and from M-Shwari, Ziidi or Etica MMF, once the person
/// added it (decision 0026 item 5), is an own transfer. The accounts it
/// made before that was asked stay, as added; version 4 gives agent
/// withdrawals and deposits stored before they moved to and from a cash
/// account their side there ([linkStoredAgentCash]); version 5 keeps
/// payments whose messages read the same ([removeMessageCopies]), and gives
/// money the person said moved to or from an account that gets no messages
/// its side there ([writeStoredQuietSides]); version 6 reposts the journal,
/// where a payment in another currency than its account, such as a card
/// payment abroad, now moves the account by what it took.
const balancesRepairVersion = 6;

/// The readers' versions as one text, such as `0.4.0 kcb@0.4.2,mpesa@0.5.0`:
/// the engine's [engine] and each pack's in [packs], by pack id, in order.
String readersVersion(String engine, Map<String, String> packs) {
  final ids = packs.keys.toList()..sort();
  return '$engine ${[for (final id in ids) '$id@${packs[id]}'].join(',')}';
}

/// Puts right, once per [balancesRepairVersion] and again whenever the
/// message readers change ([readers], see [readersVersion]; decision 0030,
/// rule 6), the money counted twice by earlier versions, keeping every
/// message:
///
/// * a bank's notice on M-Pesa and M-Pesa's own message for the same money
///   in ([TwinMatch.walletCredit]) kept as two transactions, which doubled
///   the wallet: merged as new messages now merge ([mergeStoredWalletCredits]);
/// * rows made twice from one message ([removeMessageCopies]);
/// * own transfers paired by amount and time that what the messages print
///   now rules out ([unpairRuledOutMoves]);
/// * money sent to or received from M-Shwari, Ziidi or Etica, stored as
///   plain payments: once the person added that product, each becomes an
///   own transfer with its account ([syncSavingsAccounts]); until they
///   answer, each waits as one (see `FamilyHold`). Payments the person
///   matched by hand or said went elsewhere stay as they are;
/// * money the person said moved to or from an account that gets no
///   messages, such as cash, still waiting for its other side
///   ([writeStoredQuietSides]).
///
/// Then matches own transfers again over the whole history, with what the
/// readers now read, and reposts the whole journal from the records, which
/// reverses any entry the records no longer hold. Returns null when it had
/// already run for these readers.
///
/// With [spaces], first, once per [spaceLeakRepairVersion], takes out of
/// the space the copies of messages that the space reading their account
/// holds too ([removeLeakedCopies]).
///
/// Before the check, once per space each and never again, each under its
/// own key, it puts right what only an earlier version left, which run
/// again later could undo what the person or an import did since:
///
/// * puts back apart a payment Fuliza paid for in full and Fuliza's notice
///   for it, which print one code, kept as one ([splitFulizaNotices]); run
///   again it would bring back a payment the person removed;
/// * merges into a payment in another currency the statement line an
///   earlier version stored beside it ([mergeStatementCopiesAbroad]); run
///   again it could take a real line the person or an import added.
Future<BalancesRepair?> repairBalancesOnce(
  AppDatabase db, {
  String? readers,
  SpacesOnPhone? spaces,
}) async {
  final settings = DriftAppSettingsRepository(db);
  if (spaces != null) {
    try {
      await repairSpaceLeakOnce(db, spaces);
    } on Object catch (error) {
      // Another space could not be opened: the repair runs again next
      // time, and the rest goes ahead now.
      if (kDebugMode) debugPrint('Repairing copies across spaces: $error');
    }
  }
  final fulizaSplit = await _onceOnly(db, fulizaSplitKey, splitFulizaNotices);
  final copiesAbroad = await _onceOnly(
    db,
    statementCopiesAbroadKey,
    mergeStatementCopiesAbroad,
  );
  final done = await settings.readJson(balancesRepairKey);
  final version = done?['version'];
  if (version is int &&
      version >= balancesRepairVersion &&
      (readers == null || done?['readers'] == readers)) {
    if (fulizaSplit + copiesAbroad > 0) {
      await JournalRepository.markForRebuild(db);
      await JournalRepository(db).sync();
    }
    return null;
  }
  final repaired = await repairBalances(db);
  await settings.writeJson(balancesRepairKey, {
    'version': balancesRepairVersion,
    'readers': ?readers ?? done?['readers'],
  });
  return (
    copies: repaired.copies + copiesAbroad,
    walletCredits: repaired.walletCredits,
    unpaired: repaired.unpaired,
    paired: repaired.paired,
    fulizaSplit: fulizaSplit,
    quietSides: repaired.quietSides,
  );
}

/// Where a space's settings note that [splitFulizaNotices] ran.
const fulizaSplitKey = 'ledger.fulizaNoticesSplit';

/// Where a space's settings note that [mergeStatementCopiesAbroad] ran.
const statementCopiesAbroadKey = 'ledger.statementCopiesAbroadMerged';

/// Runs [step] in [db] unless its [key] says it ran: a step that puts right
/// what only an earlier version left, run once per space. A step returns
/// null when it could not finish, such as for want of a day's rates, and
/// runs again next time. Returns what it changed.
Future<int> _onceOnly(
  AppDatabase db,
  String key,
  Future<int?> Function(AppDatabase db) step,
) async {
  final settings = DriftAppSettingsRepository(db);
  if (await settings.readJson(key) != null) return 0;
  final changed = await db.transaction(() => step(db));
  if (changed != null) await settings.writeJson(key, {'done': true});
  return changed ?? 0;
}

/// Where a space's settings keep the version of [removeLeakedCopies] it
/// ran.
const spaceLeakRepairKey = 'spaces.leakRepaired';

/// The version of the repair of messages stored in two spaces.
const spaceLeakRepairVersion = 1;

/// Runs [removeLeakedCopies] for [db] once per [spaceLeakRepairVersion].
/// Returns null when it had already run.
Future<LeakRepair?> repairSpaceLeakOnce(
  AppDatabase db,
  SpacesOnPhone spaces,
) async {
  final settings = DriftAppSettingsRepository(db);
  final done = (await settings.readJson(spaceLeakRepairKey))?['version'];
  if (done is int && done >= spaceLeakRepairVersion) return null;
  final repaired = await removeLeakedCopies(db, spaces);
  await settings.writeJson(spaceLeakRepairKey, {
    'version': spaceLeakRepairVersion,
  });
  return repaired;
}

/// The work of [repairBalancesOnce], safe to run again.
Future<BalancesRepair> repairBalances(AppDatabase db) async {
  final fixed = await db.transaction(
    () async => (
      copies: await removeMessageCopies(db),
      walletCredits: await mergeStoredWalletCredits(db),
      unpaired: await unpairRuledOutMoves(db),
      quietSides: await writeStoredQuietSides(db),
    ),
  );
  // Turns the money moved to and from the M-Pesa family's accounts the
  // person has (decision 0026) into own transfers.
  await syncSavingsAccounts(db);
  await linkStoredAgentCash(db);
  final paired = await DriftTransactionsRepository(db).pairOwnTransfers();
  await JournalRepository.markForRebuild(db);
  await JournalRepository(db).sync();
  return (
    copies: fixed.copies,
    walletCredits: fixed.walletCredits,
    unpaired: fixed.unpaired,
    paired: paired,
    fulizaSplit: 0,
    quietSides: fixed.quietSides,
  );
}

/// Merges each bank notice on M-Pesa into M-Pesa's own message for the
/// same money, as [findTwin] pairs them for new messages: the same
/// reference first, then the M-Pesa message naming the same sender, then
/// the nearest in time, one notice to one M-Pesa message. The M-Pesa
/// message stays the record (its receipt, time and balance) and keeps the
/// notice's message as its twin, so reading or clearing either treats them
/// as one. Returns how many notices were merged.
Future<int> mergeStoredWalletCredits(AppDatabase db) async {
  final t = db.transactions;
  final rows =
      await (db.select(t)
            ..where(
              (t) =>
                  t.direction.equalsValue(TransactionDirection.inflow) &
                  t.source.equalsValue(TransactionSource.sms) &
                  t.messageHash.isNotNull(),
            )
            ..orderBy([
              (t) => OrderingTerm.asc(t.occurredAt),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .get();
  final taken = <int>{};
  var merged = 0;
  for (final notice in rows) {
    if (taken.contains(notice.id)) continue;
    if (!walletNoticeBanks.contains(packOf(notice.readBy))) continue;
    final incoming = twinFactsOf(notice);
    ({TransactionRecord record, TwinMatch match, bool named, Duration gap})?
    best;
    for (final wallet in rows) {
      if (wallet.id == notice.id ||
          wallet.accountId != notice.accountId ||
          taken.contains(wallet.id)) {
        continue;
      }
      final facts = twinFactsOf(wallet);
      final match = twinMatch(facts, incoming);
      if (match == null) continue;
      if (match == TwinMatch.walletCredit &&
          walletCreditSide(facts, incoming) != true) {
        continue;
      }
      final named = walletCreditNamesAgree(facts, incoming);
      final gap = wallet.occurredAt.difference(notice.occurredAt).abs();
      if (best == null ||
          match.index < best.match.index ||
          (match == best.match && named && !best.named) ||
          (match == best.match && named == best.named && gap < best.gap)) {
        best = (record: wallet, match: match, named: named, gap: gap);
      }
    }
    if (best == null) continue;
    final wallet = best.record;
    // A notice that already held a twin of its own: that message stays out
    // when the records are read again.
    if (notice.twinMessageHash case final extra?) {
      await db
          .into(db.setAsideMessages)
          .insertOnConflictUpdate(
            SetAsideMessagesCompanion.insert(messageHash: extra),
          );
    }
    await mergeTwin(db, wallet, notice.toCompanion(true), match: best.match);
    await _removeInto(db, notice, wallet);
    taken
      ..add(notice.id)
      ..add(wallet.id);
    merged++;
  }
  return merged;
}

/// Removes rows made twice from one message: a second row with the same
/// message as another, or one whose message another row already holds as
/// its twin. The oldest row stays. Two rows from one text that prints
/// neither its time nor a code are two messages unless they arrived
/// together (see [isSameMessage]). Returns how many were removed.
Future<int> removeMessageCopies(AppDatabase db) async {
  final rows = await (db.select(
    db.transactions,
  )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
  bool same(TransactionRecord a, TransactionRecord b) => isSameMessage(
    storedAt: a.occurredAt,
    at: b.occurredAt,
    namesItself: printsCode(a.receiptNo) || printsCode(b.receiptNo),
  );
  // The rows kept for each message text, oldest first.
  final byHash = <String, List<TransactionRecord>>{};
  var removed = 0;
  final gone = <int>{};
  for (final r in rows) {
    final hash = r.messageHash;
    if (hash == null) continue;
    final kept = byHash[hash] ??= [];
    final first = kept.where((k) => same(k, r)).firstOrNull;
    if (first == null) {
      kept.add(r);
      continue;
    }
    await _removeInto(db, r, first);
    gone.add(r.id);
    removed++;
  }
  for (final r in rows) {
    final twin = r.twinMessageHash;
    if (twin == null || gone.contains(r.id)) continue;
    for (final copy in byHash[twin] ?? const <TransactionRecord>[]) {
      if (copy.id == r.id || gone.contains(copy.id)) continue;
      if (copy.accountId != r.accountId || copy.amountMinor != r.amountMinor) {
        continue;
      }
      // A twin is merged only within a day of its row (see twinMatch); a
      // text with no code of its own within minutes.
      final gap = copy.occurredAt.difference(r.occurredAt).abs();
      if (gap >
          (printsCode(copy.receiptNo) ? sameReceiptWindow : twinWindow) +
              sameArrivalWindow) {
        continue;
      }
      await _removeInto(db, copy, r);
      gone.add(copy.id);
      removed++;
      break;
    }
  }
  return removed;
}

/// Merges each statement line stored beside a payment its message gave in
/// another currency than its account, such as a card payment abroad in
/// dollars on a shilling account: before statements matched them, the
/// line for it was added too, so the money came off the account and
/// counted as spending twice.
///
/// Such a line is one with only a date (as a bank's statement prints it,
/// midnight at [statementDateOffset]) on the payment's day there, the same
/// way on the same account, in the account's currency, with no reference
/// of the same kind that differs, whose amount is what the payment took:
/// what the rate the person got gives, when the payment has one against
/// the account's currency, else an amount that agrees with it as a card
/// payment and its account's debit do ([cardAmountsAgree]). A payment with
/// more than one such line, or a line such for more than one payment, is
/// left as it is: either could be a real purchase. The payment stays,
/// taking what the person set on the line, and the line's amount as the
/// rate they got ([rateGotFrom]) when it has none.
///
/// Returns how many lines were merged, or null, merging nothing, when a
/// payment with lines on its day could not be read in its account's
/// currency for want of its day's rates.
Future<int?> mergeStatementCopiesAbroad(AppDatabase db) async {
  final currencies = {
    for (final a in await db.select(db.accounts).get()) a.id: a.currency,
  };
  final rows =
      await (db.select(db.transactions)..orderBy([
            (t) => OrderingTerm.asc(t.occurredAt),
            (t) => OrderingTerm.asc(t.id),
          ]))
          .get();
  final payments = [
    for (final r in rows)
      if (r.source == TransactionSource.sms &&
          r.kind != TransactionKind.correction &&
          currencies[r.accountId] != null &&
          currencies[r.accountId] != r.currency)
        r,
  ];
  if (payments.isEmpty) return 0;
  final converter = await storedCurrencyConverter(db);
  CalendarDate dayOf(DateTime at) => CalendarDate.of(at, statementDateOffset);
  bool dateOnly(TransactionRecord line) {
    final t = line.occurredAt.toUtc().add(statementDateOffset);
    return t.hour == 0 && t.minute == 0 && t.second == 0;
  }

  final lines = [
    for (final r in rows)
      if (r.source == TransactionSource.statement &&
          currencies[r.accountId] == r.currency &&
          dateOnly(r))
        r,
  ];
  bool receiptsDiffer(TransactionRecord a, TransactionRecord b) {
    final ra = a.receiptNo?.trim().toUpperCase() ?? '';
    final rb = b.receiptNo?.trim().toUpperCase() ?? '';
    return ra.isNotEmpty && ra.length == rb.length && ra != rb;
  }

  // Each payment's lines that could be its copy, and the amount it took.
  final fits = <TransactionRecord, (int, List<TransactionRecord>)>{};
  for (final payment in payments) {
    final currency = currencies[payment.accountId]!;
    final day = dayOf(payment.occurredAt);
    final sameDay = [
      for (final line in lines)
        if (line.accountId == payment.accountId &&
            line.direction == payment.direction &&
            dayOf(line.occurredAt) == day &&
            !receiptsDiffer(line, payment))
          line,
    ];
    if (sameDay.isEmpty) continue;
    final inAccount = recordIn(payment, currency, converter);
    if (inAccount == null) return null;
    final rateGot =
        payment.fxRateMicros != null && payment.fxRateCurrency == currency;
    // A rate kept in millionths gives back what was taken only to within a
    // little rounding.
    final rounding = inAccount ~/ 1000 > claimToleranceMinor(currency)
        ? inAccount ~/ 1000
        : claimToleranceMinor(currency);
    fits[payment] = (
      inAccount,
      [
        for (final line in sameDay)
          if (rateGot
              ? (line.amountMinor - inAccount).abs() <= rounding
              : cardAmountsAgree(
                  foreignInBase: inAccount,
                  accountInBase: line.amountMinor,
                ))
            line,
      ],
    );
  }
  final claims = <int, int>{};
  for (final (_, candidates) in fits.values) {
    for (final line in candidates) {
      claims[line.id] = (claims[line.id] ?? 0) + 1;
    }
  }
  var merged = 0;
  for (final MapEntry(key: payment, value: (inAccount, candidates))
      in fits.entries) {
    if (candidates.length != 1 || claims[candidates.single.id] != 1) continue;
    final line = candidates.single;
    final currency = currencies[payment.accountId]!;
    if (payment.fxRateMicros == null) {
      final rate = rateGotFrom(
        payment,
        line.amountMinor,
        currency,
        atDayRates: inAccount,
      );
      if (rate != null) {
        await DriftTransactionsRepository(db)
            .setRateGot(payment.id, currency: currency, rate: rate);
      }
    }
    await _removeInto(db, line, payment);
    merged++;
  }
  return merged;
}

/// Removes [copy], the same money as [kept]: what the person set on the
/// copy and does not have on [kept] moves there, and so do its links.
Future<void> _removeInto(
  AppDatabase db,
  TransactionRecord copy,
  TransactionRecord kept,
) async {
  final now = await (db.select(
    db.transactions,
  )..where((t) => t.id.equals(kept.id))).getSingle();
  await (db.update(db.transactions)..where((t) => t.id.equals(kept.id))).write(
    TransactionsCompanion(
      categoryOverrideId: Value(
        now.categoryOverrideId ?? copy.categoryOverrideId,
      ),
      payeeId: Value(now.payeeId ?? copy.payeeId),
      item: Value(now.item ?? copy.item),
      goalId: Value(now.goalId ?? copy.goalId),
      debtId: Value(now.debtId ?? copy.debtId),
      lentLoanId: Value(now.lentLoanId ?? copy.lentLoanId),
      transferAccountId: Value(now.transferAccountId ?? copy.transferAccountId),
    ),
  );
  for (final table in ['sale_payments', 'quick_records']) {
    await db.customStatement(
      'UPDATE $table SET transaction_id = ? WHERE transaction_id = ?',
      [kept.id, copy.id],
    );
  }
  await db.customStatement(
    'INSERT OR IGNORE INTO transaction_tags (transaction_id, tag_id) '
    'SELECT ?, tag_id FROM transaction_tags WHERE transaction_id = ?',
    [kept.id, copy.id],
  );
  await (db.update(db.transactions)
        ..where((t) => t.transferPairId.equals(copy.id)))
      .write(const TransactionsCompanion(transferPairId: Value(null)));
  await (db.delete(db.transactions)..where((t) => t.id.equals(copy.id))).go();
}
