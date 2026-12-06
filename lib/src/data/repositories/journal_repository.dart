import 'dart:async';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show KeepAliveLink;

import '../../core/money/exchange_rates.dart';
import '../../domain/books/book_account.dart';
import '../../domain/books/books.dart';
import '../../domain/books/journal.dart';
import '../../domain/books/journal_balances.dart';
import '../../domain/ledger/balances.dart';
import '../../domain/ledger/cross_currency_transfers.dart';
import '../../domain/ledger/ledger_entry.dart';
import '../../domain/split/split_payment.dart';
import '../currency/currency_service.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';
import 'accounts_repository.dart';
import 'app_settings_repository.dart';
import 'balance_records_repository.dart';
import 'fuliza_tracking.dart';
import 'split_repository.dart';
import 'transactions_repository.dart';

/// What one [JournalRepository.sync] or [JournalRepository.rebuild] did.
class JournalSync {
  const JournalSync({required this.posted, required this.reversed});

  static const none = JournalSync(posted: 0, reversed: 0);

  /// New entries posted, replacements included.
  final int posted;

  /// Entries reversed: their source changed or is gone.
  final int reversed;

  bool get changed => posted > 0 || reversed > 0;

  @override
  String toString() => 'JournalSync(posted: $posted, reversed: $reversed)';
}

/// The open space's double-entry journal (decision 0018), kept in the
/// space's own database. Balances, On hand and everything that shows money
/// held read it through [read].
///
/// Entries are worked out with [postJournal]. [sync] reposts only the
/// accounts the database's triggers marked as changed (see `JournalDirty`);
/// [rebuild] reposts every account, for the upgrade and for repair. Either
/// way an entry whose source changed (a recategorise, a move, an own
/// transfer matched or unmatched) or is gone gets a reversal and then the
/// new entry. Nothing is edited or deleted, and running either again
/// changes nothing.
///
/// An own transfer's money out clears what the transfer lost on the way,
/// and a transfer across currencies posts an exchange entry for each side,
/// so a side's entries depend on the other side too: when one side's
/// entry changes and the other is on an account not being reposted,
/// [sync] reposts that account as well. Exchange entries cost the exchange
/// at the rates kept with the space; when those change, the accounts of
/// transfers across currencies are reposted.
class JournalRepository {
  JournalRepository(this._db, {DateTime Function()? clock, this._changes})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  /// The ledger's changes, the same updates `ledgerChangesProvider` counts.
  final Stream<void>? _changes;
  StreamSubscription<void>? _counting;
  int _generation = 0;

  /// How many changes the ledger has seen since this was first asked, so
  /// [readJournal] can share one read per change. A plain counter fed by
  /// the database rather than provider state: touching
  /// `ledgerChangesProvider` (or a provider that depends on the ledger)
  /// part-way through a provider would rebuild one that is only read, not
  /// listened to, mid-computation, and it would then wait for good.
  int get generation {
    _counting ??= _changes?.listen((_) => _generation++);
    return _generation;
  }

  /// Stops counting changes.
  void dispose() => _counting?.cancel();

  /// The records of [accountIds], or of every account, read as balances
  /// read them but in their accounts' own currencies, and the other sides
  /// of their own transfers where those are on another account, by id.
  ///
  /// A transaction in another currency than its account, such as a card
  /// payment abroad, reads as what it moved the account by: at the rate the
  /// bank took for it (the rate the person got) or else [converter]'s rates
  /// of its day, and is in `moved` as it moved, by id (see [postJournal]).
  /// Without a rate it keeps its own currency and posts alone.
  Future<
    ({
      List<AccountOpening> accounts,
      List<LedgerEntry> history,
      Map<int, BookCategory> categories,
      Map<int, LedgerEntry> partners,
      Map<int, LedgerEntry> moved,
    })
  >
  _records(Set<int>? accountIds, CurrencyConverter converter) async {
    final transactions = DriftTransactionsRepository(
      _db,
      converter: converter,
      inAccountCurrency: true,
    );
    final history = [
      ...await transactions.ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
        accountIds: accountIds,
      ),
      // What switched payments left where their account lives: they move
      // the account and Held for that space (decision 0027).
      ...await BalanceRecordsReader(_db).ledgerEntries(accountIds: accountIds),
    ];
    final partners = <int, LedgerEntry>{};
    if (accountIds != null) {
      final here = {for (final e in history) e.id};
      final away = [
        for (final e in history)
          if (e.transferPairId case final id? when !here.contains(id)) id,
      ];
      // A few at a time, well inside SQLite's limit on variables.
      for (var i = 0; i < away.length; i += 500) {
        final ids = away.sublist(i, min(i + 500, away.length)).toSet();
        for (final e in await transactions.ledgerEntries(
          from: DateTime.utc(1970),
          to: DateTime.utc(9999),
          ids: ids,
        )) {
          partners[e.id] = e;
        }
      }
    }
    final abroad = [
      for (final e in history)
        if (e.originalCurrency != null) e.id,
    ];
    final moved = <int, LedgerEntry>{};
    for (var i = 0; i < abroad.length; i += 500) {
      for (final e in await DriftTransactionsRepository(_db).ledgerEntries(
        from: DateTime.utc(1970),
        to: DateTime.utc(9999),
        ids: abroad.sublist(i, min(i + 500, abroad.length)).toSet(),
      )) {
        moved[e.id] = e;
      }
    }
    return (
      accounts: [
        for (final a in await DriftAccountsRepository(
          _db,
        ).openings(betweenSpaces: true))
          if (accountIds == null || accountIds.contains(a.id)) a,
      ],
      history: await _withParts(history),
      categories: {
        for (final c in await _db.select(_db.categories).get())
          c.id: (key: c.key, type: c.type),
      },
      partners: partners,
      moved: {for (final e in await _withParts(moved.values.toList())) e.id: e},
    );
  }

  /// [entries] with each split payment carrying its parts, so the journal
  /// posts one line per part.
  Future<List<LedgerEntry>> _withParts(List<LedgerEntry> entries) async {
    final ids = {
      for (final e in entries)
        if (!e.isBalanceRecord) e.id,
    };
    if (ids.isEmpty) return entries;
    final parts = <int, List<TransactionPart>>{};
    final list = ids.toList();
    for (var i = 0; i < list.length; i += 500) {
      parts.addAll(
        await SplitRepository(_db)
            .partsOf(list.sublist(i, min(i + 500, list.length)).toSet()),
      );
    }
    if (parts.isEmpty) return entries;
    final split = <int, List<LedgerEntry>>{};
    for (final p in await withSplitParts(_db, entries, parts: parts)) {
      if (p.isSplitPart) (split[p.id] ??= []).add(p);
    }
    return [
      for (final e in entries)
        if (split[e.id] case final ps? when !e.isBalanceRecord)
          e.withSplitParts(ps)
        else
          e,
    ];
  }

  /// Reposts the accounts marked as changed since the last sync, and the
  /// accounts of own transfers across currencies and of transactions in
  /// another currency than their account when the rates they were posted
  /// at changed.
  Future<JournalSync> sync() => _db.transaction(() async {
    await _markExchangesIfRatesChanged();
    final dirty = {
      for (final d in await _db.select(_db.journalDirty).get()) d.accountId,
    };
    if (dirty.isEmpty) return JournalSync.none;
    final done = await _repost(dirty.contains(_rebuildAll) ? null : dirty);
    await (_db.delete(
      _db.journalDirty,
    )..where((d) => d.accountId.isIn(dirty))).go();
    return done;
  });

  /// Reposts every account, and reverses entries that belong to none.
  Future<JournalSync> rebuild() => _db.transaction(() async {
    await _markExchangesIfRatesChanged();
    final done = await _repost(null);
    await _db.delete(_db.journalDirty).go();
    return done;
  });

  /// What the rates the exchange entries use were last posted at (see
  /// [CurrencyService.storedRatesSignature]), as this repository last
  /// saw it.
  String? _seenRates;

  static const _ratesPostedKey = 'journal.exchangeRates';

  /// What the rates are read for when posting, kept with the rates they
  /// were posted at: version 2 also moves an account by what a payment in
  /// another currency took from it, so the accounts of such payments are
  /// posted again once after the update.
  static const _ratesUse = 2;

  /// Marks the accounts of own transfers across currencies, and of
  /// transactions in another currency than their account, for reposting
  /// when the rates have changed since they were posted: a day's rate kept
  /// later, or a rate the person set, changes what an exchange cost and
  /// what a card payment abroad took from its account.
  Future<void> _markExchangesIfRatesChanged() async {
    final signature = await CurrencyService.storedRatesSignature(_db);
    if (signature == _seenRates) return;
    final settings = DriftAppSettingsRepository(_db);
    final posted = await settings.readJson(_ratesPostedKey);
    if (posted?['signature'] != signature || posted?['use'] != _ratesUse) {
      final accounts = await _db
          .customSelect(
            'SELECT DISTINCT t.account_id AS id FROM transactions t '
            'INNER JOIN transactions p ON p.id = t.transfer_pair_id '
            'WHERE p.currency <> t.currency '
            'UNION SELECT t.account_id AS id FROM transactions t '
            'INNER JOIN accounts a ON a.id = t.account_id '
            'WHERE t.currency <> a.currency',
            readsFrom: {_db.transactions, _db.accounts},
          )
          .map((row) => row.read<int>('id'))
          .get();
      for (final id in accounts) {
        await _db
            .into(_db.journalDirty)
            .insertOnConflictUpdate(
              JournalDirtyCompanion(accountId: Value(id)),
            );
      }
      await settings.writeJson(_ratesPostedKey, {
        'signature': signature,
        'use': _ratesUse,
      });
    }
    _seenRates = signature;
  }

  /// Reposts [accountIds], or everything, and then the accounts of the
  /// other sides of own transfers whose entry changed.
  Future<JournalSync> _repost(Set<int>? accountIds) async {
    var posted = 0;
    var reversed = 0;
    final done = {...?accountIds};
    var next = accountIds;
    while (true) {
      final (sync, others) = await _repostOnce(next);
      posted += sync.posted;
      reversed += sync.reversed;
      if (next == null) break;
      next = others.difference(done);
      if (next.isEmpty) break;
      done.addAll(next);
    }
    return JournalSync(posted: posted, reversed: reversed);
  }

  /// Reposts [accountIds], or everything. Also says which other accounts
  /// hold the other sides of own transfers whose entry changed.
  Future<(JournalSync, Set<int>)> _repostOnce(Set<int>? accountIds) async {
    final converter = await CurrencyService.storedConverter(_db);
    final r = await _records(accountIds, converter);
    final byId = {for (final e in r.history) e.id: e};
    // Day rates are read only for a transfer across currencies.
    final acrossCurrencies = r.history.any(
      (e) => switch (e.transferPairId) {
        final id? => switch (byId[id] ?? r.partners[id]) {
          final other? => other.currency != e.currency,
          null => false,
        },
        null => false,
      },
    );
    final wanted = postJournal(
      accounts: r.accounts,
      history: r.history,
      categories: r.categories,
      partners: r.partners,
      moved: r.moved,
      rateOn: acrossCurrencies ? dayRatesOf(converter) : null,
    );
    final rates = {
      for (final t in await (_db.select(
        _db.transactions,
      )..where((t) => t.fxRateMicros.isNotNull())).get())
        t.id: t.fxRateMicros!,
    };
    // An exchange entry converts as its side's transaction does.
    int? rateOf(JournalEntry e) =>
        e.source == JournalSource.transaction ||
            e.source == JournalSource.exchange
        ? rates[e.sourceId]
        : null;

    final byKey = <(JournalSource, int), List<_Stored>>{};
    for (final s in await _live(accountIds)) {
      (byKey[(s.row.sourceKind, s.row.sourceId)] ??= []).add(s);
    }
    var posted = 0;
    var reversed = 0;
    // Transactions whose entries were posted or reversed.
    final changed = <int>{};
    final now = _clock();
    final writes = _JournalWrites();
    for (final e in wanted) {
      final shape = _shape(e.at, e.memo, e.accountId, [
        for (final l in e.lines) (l.account.key, l.amountMinor, e.currency),
      ], rateOf(e));
      final stored = byKey.remove((e.source, e.sourceId)) ?? const [];
      var kept = false;
      for (final s in stored) {
        if (!kept && s.shape == shape) {
          kept = true;
        } else {
          writes.reverse(s, now);
          reversed++;
          if (e.source == JournalSource.transaction) changed.add(e.sourceId);
        }
      }
      if (kept) continue;
      writes.post(e, rateOf(e), now);
      posted++;
      if (e.source == JournalSource.transaction) changed.add(e.sourceId);
    }
    for (final gone in byKey.values.expand((s) => s)) {
      writes.reverse(gone, now);
      reversed++;
    }
    await writes.flush(_db);
    final here = {for (final e in r.history) e.id};
    final away = [
      for (final e in r.history)
        if (changed.contains(e.id))
          if (e.transferPairId case final id? when !here.contains(id)) id,
    ];
    final others = <int>{};
    for (var i = 0; accountIds != null && i < away.length; i += 500) {
      final ids = away.sublist(i, min(i + 500, away.length));
      final t = _db.transactions;
      others.addAll(
        await (_db.selectOnly(t, distinct: true)
              ..addColumns([t.accountId])
              ..where(t.id.isIn(ids)))
            .map((row) => row.read(t.accountId)!)
            .get(),
      );
    }
    return (JournalSync(posted: posted, reversed: reversed), others);
  }

  /// Entries (`j`) that are neither reversed nor reversals.
  static const _liveOnly =
      'j.reverses IS NULL AND j.id NOT IN '
      '(SELECT reverses FROM journal_entries WHERE reverses IS NOT NULL)';

  /// Entries that are neither reversed nor reversals, with their postings:
  /// those of [accountIds], or all of them.
  Future<List<_Stored>> _live(Set<int>? accountIds) async {
    final ids = accountIds?.toList();
    final rows = await _withPostings(
      '$_liveOnly'
      '${ids == null ? '' : ' AND j.account_id IN (${List.filled(ids.length, '?').join(', ')})'}',
      [for (final id in ids ?? const <int>[]) Variable(id)],
    );
    return [
      for (final (row, lines) in rows)
        _Stored(
          row,
          lines,
          _shape(row.occurredAt, row.memo, row.accountId, [
            for (final p in lines) (p.account, p.amountMinor, p.currency),
          ], lines.firstOrNull?.rateMicros),
        ),
    ];
  }

  /// The journal entries matching [where] (on `j`, the entries table) with
  /// their postings, in the order they were posted.
  ///
  /// One query read column by column: the typed join drift builds reads
  /// every column of both tables through a map per row, which took most of
  /// a journal read.
  Future<List<(JournalEntryRow, List<Posting>)>> _withPostings(
    String? where, [
    List<Variable<Object>> variables = const [],
  ]) async {
    final j = _db.journalEntries;
    final p = _db.postings;
    final types = _db.typeMapping;
    final rows = await _db
        .customSelect(
          'SELECT j.id, j.occurred_at, j.source_kind, j.source_id, j.memo, '
          'j.reverses, j.recorded_at, j.account_id, p.id AS posting_id, '
          'p.account, p.amount_minor, p.currency, p.rate_micros '
          'FROM journal_entries j LEFT JOIN postings p ON p.entry_id = j.id'
          '${where == null ? '' : ' WHERE $where'} ORDER BY j.id, p.id',
          variables: variables,
          readsFrom: {j, p},
        )
        .get();
    final out = <(JournalEntryRow, List<Posting>)>[];
    final sources = <String, JournalSource>{};
    for (final row in rows) {
      final data = row.data;
      final id = data['id']! as int;
      if (out.isEmpty || out.last.$1.id != id) {
        final kind = data['source_kind']! as String;
        out.add((
          JournalEntryRow(
            id: id,
            occurredAt: types.read(DriftSqlType.dateTime, data['occurred_at'])!,
            sourceKind: sources[kind] ??= $JournalEntriesTable
                .$convertersourceKind
                .fromSql(kind),
            sourceId: data['source_id']! as int,
            memo: data['memo'] as String?,
            reverses: data['reverses'] as int?,
            recordedAt: types.read(DriftSqlType.dateTime, data['recorded_at'])!,
            accountId: data['account_id'] as int?,
          ),
          [],
        ));
      }
      final postingId = data['posting_id'] as int?;
      if (postingId == null) continue;
      out.last.$2.add(
        Posting(
          id: postingId,
          entryId: id,
          account: data['account']! as String,
          amountMinor: data['amount_minor']! as int,
          currency: data['currency']! as String,
          rateMicros: data['rate_micros'] as int?,
        ),
      );
    }
    return out;
  }

  /// Every stored entry, reversals and the entries they cancel included (so
  /// they net out), after a [sync]. With [converter], postings in another
  /// currency count in its base, at the rate the person got for their
  /// transaction or else the rates of the day, as transactions do; without
  /// a rate they keep their own currency.
  ///
  /// What an account holds or owes in another currency than the base is
  /// worth what it holds, each amount at the rates of the day it came in,
  /// so later moves of the rate do not change it; what leaves takes the
  /// oldest money first. Summing every posting at the rate of its own day
  /// instead, money that came in at one rate and left at another would
  /// leave a balance the account does not hold. Entries made here, never
  /// stored, keep it so ([_revalued]), against Currency exchange.
  ///
  /// With [live], only what the journal says now: entries that are neither
  /// reversed nor reversals, which add up to the same balances. The books
  /// read it, so each source has one entry.
  Future<List<JournalEntry>> entries({
    CurrencyConverter? converter,
    bool live = false,
  }) async {
    await sync();
    final byEntry = [
      for (final (row, postings) in await _withPostings(
        live ? _liveOnly : null,
      ))
        if (postings.isNotEmpty) (row, postings),
    ];
    final got = converter == null
        ? const <int, TransactionRecord>{}
        : {
            for (final t in await (_db.select(
              _db.transactions,
            )..where((t) => t.fxRateMicros.isNotNull())).get())
              t.id: t,
          };
    final out = <JournalEntry>[];
    // Each account's own postings in another currency than the base: when,
    // the amount in that currency, and in the base.
    final held = <(BookAccount, String), List<(DateTime, int, int)>>{};
    for (final (row, postings) in byEntry) {
      // An entry's postings share one currency.
      final currency = postings.first.currency;
      // An exchange entry converts as its side's transaction does, so
      // Money in transit clears in the base as well. The rate the person
      // got is against the transaction's own currency: a card payment's
      // side in its account's currency converts at the day's rates.
      final record = switch (row.sourceKind) {
        JournalSource.transaction ||
        JournalSource.exchange => switch (got[row.sourceId]) {
          final t? when t.currency == currency => t,
          _ => null,
        },
        _ => null,
      };
      int? inBase(int minor) {
        if (converter == null || currency == converter.base) return minor;
        return converter
            .convert(
              minor,
              currency,
              row.occurredAt,
              gotCurrency: record?.fxRateCurrency,
              gotRate: record?.fxRateMicros == null
                  ? null
                  : record!.fxRateMicros! / 1e6,
            )
            ?.baseMinor;
      }

      final converted = [
        for (final l in postings)
          if (BookAccount.parse(l.account) case final account?)
            (account, inBase(l.amountMinor)),
      ];
      final allConverted = converted.every((c) => c.$2 != null);
      final lines = allConverted
          ? [for (final (a, m) in converted) JournalLine(a, m!)]
          : [
              for (final l in postings)
                if (BookAccount.parse(l.account) case final account?)
                  JournalLine(account, l.amountMinor),
            ];
      // Rounding each line on its own can leave a unit over: the largest
      // line takes it, so the entry still balances.
      if (allConverted && lines.length > 1) {
        final over = lines.fold(0, (s, l) => s + l.amountMinor);
        if (over != 0) {
          var big = 0;
          for (var i = 1; i < lines.length; i++) {
            if (lines[i].amountMinor.abs() > lines[big].amountMinor.abs()) {
              big = i;
            }
          }
          lines[big] = JournalLine(
            lines[big].account,
            lines[big].amountMinor - over,
          );
        }
      }
      if (allConverted && converter != null && currency != converter.base) {
        // [lines] follow the postings whose accounts parse.
        var i = 0;
        for (final l in postings) {
          if (BookAccount.parse(l.account) == null) continue;
          final line = lines[i++];
          if (!_heldByAnAccount(line.account)) continue;
          (held[(line.account, currency)] ??= []).add((
            row.occurredAt,
            l.amountMinor,
            line.amountMinor,
          ));
        }
      }
      out.add(
        JournalEntry(
          source: row.sourceKind,
          sourceId: row.sourceId,
          at: row.occurredAt,
          currency: allConverted && converter != null
              ? converter.base
              : currency,
          accountId: row.accountId,
          memo: row.memo,
          lines: lines,
        ),
      );
    }
    if (converter != null) out.addAll(_revalued(held, converter));
    return out;
  }

  /// The journal's balances, after a [sync] (see [entries]), and what each
  /// transaction posted ([JournalBalances.partsOf]), including those that
  /// posted nothing.
  Future<JournalBalances> read({CurrencyConverter? converter}) async {
    final all = await entries(converter: converter);
    final j = _db.journalEntries;
    final posted =
        await (_db.selectOnly(j, distinct: true)
              ..addColumns([j.sourceId])
              ..where(j.sourceKind.equalsValue(JournalSource.transaction)))
            .map((row) => row.read(j.sourceId)!)
            .get();
    return JournalBalances(all, posted: posted.toSet());
  }

  /// Each account's stored balance in each currency from entries dated
  /// before [at] (all of them without), positive in the account's normal
  /// direction. Reversals and the entries they cancel both count, so they
  /// net out.
  Future<Map<(BookAccount, String), int>> balances({DateTime? at}) async {
    final j = _db.journalEntries;
    final p = _db.postings;
    final query = _db.select(p).join([innerJoin(j, j.id.equalsExp(p.entryId))]);
    if (at != null) query.where(j.occurredAt.isSmallerThanValue(at));
    final sums = <(String, String), int>{};
    for (final row in await query.get()) {
      final posting = row.readTable(p);
      final key = (posting.account, posting.currency);
      sums[key] = (sums[key] ?? 0) + posting.amountMinor;
    }
    return {
      for (final MapEntry(key: (key, currency), :value) in sums.entries)
        if (BookAccount.parse(key) case final account?)
          (account, currency): account.debitNormal ? value : -value,
    };
  }

  /// Entries whose postings do not sum to zero in each currency. Empty
  /// unless something is wrong.
  Future<List<int>> unbalanced() async {
    final sums = <(int, String), int>{};
    for (final p in await _db.select(_db.postings).get()) {
      final key = (p.entryId, p.currency);
      sums[key] = (sums[key] ?? 0) + p.amountMinor;
    }
    return {
      for (final MapEntry(key: (id, _), :value) in sums.entries)
        if (value != 0) id,
    }.toList()..sort();
  }

  /// What each account's reported balances do not explain: the gaps their
  /// assertions left in Not yet sorted, by account id. Accounts whose
  /// balances all reconcile are left out.
  Future<Map<int, int>> openGaps() async {
    final out = <int, int>{};
    for (final e in await entries()) {
      if (e.source != JournalSource.balanceDifference) continue;
      final id = e.accountId;
      if (id == null) continue;
      for (final l in e.lines) {
        if (l.account == BookAccount.money(id)) {
          out[id] = (out[id] ?? 0) + l.amountMinor;
        }
      }
    }
    out.removeWhere((_, gap) => gap == 0);
    return out;
  }

  /// Fills in the account of entries posted before entries carried one
  /// (version 34): the money account they post to, or their transaction's.
  static Future<void> tagAccounts(AppDatabase db) async {
    await db.customStatement(
      'UPDATE journal_entries SET account_id = source_id '
      "WHERE account_id IS NULL AND source_kind = 'opening'",
    );
    await db.customStatement(
      'UPDATE journal_entries SET account_id = (SELECT CAST(substr(p.account, '
      '7) AS INTEGER) FROM postings p WHERE p.entry_id = journal_entries.id '
      "AND p.account LIKE 'money:%' LIMIT 1) WHERE account_id IS NULL",
    );
    await db.customStatement(
      'UPDATE journal_entries SET account_id = (SELECT t.account_id FROM '
      'transactions t WHERE t.id = journal_entries.source_id) '
      'WHERE account_id IS NULL',
    );
  }

  /// Rebuilds the journal from the records after an upgrade that changed
  /// it, and logs accounts whose reported balances do not reconcile. A
  /// failure leaves the journal to the next [rebuild] from the app (see
  /// [JournalKeeper]): the space still opens.
  static Future<void> backfill(AppDatabase db) async {
    try {
      final journal = JournalRepository(db);
      await journal.rebuild();
      final open = await journal.openGaps();
      if (open.isNotEmpty && kDebugMode) {
        debugPrint('Journal accounts with balances that do not add up: $open');
      }
    } on Object catch (error) {
      if (kDebugMode) debugPrint('Building the journal failed: $error');
      await markForRebuild(db);
    }
  }

  /// Marks [db]'s whole journal to be posted again from the records at the
  /// next [sync]. Clearing a space's data removes its journal with its
  /// records; this starts it again from the accounts the space keeps.
  static Future<void> markForRebuild(AppDatabase db) => db
      .into(db.journalDirty)
      .insertOnConflictUpdate(
        const JournalDirtyCompanion(accountId: Value(_rebuildAll)),
      );

  /// Marks the whole journal for a rebuild, when an account id cannot.
  static const _rebuildAll = -1;
}

/// Adds the triggers that mark accounts for [JournalRepository.sync]: any
/// change to an account's transactions or to the account, and any change
/// to a payee or category, which can change what its transactions mean.
/// Safe to run again.
Future<void> createJournalTriggers(AppDatabase db) async {
  // Each mark skips accounts already marked rather than relying on a
  // conflict clause: in a trigger, the conflict handling of the statement
  // that fired it wins, so OR IGNORE would not hold under an upsert.
  String mark(String id) =>
      'INSERT INTO journal_dirty (account_id) SELECT $id WHERE NOT EXISTS '
      '(SELECT 1 FROM journal_dirty WHERE account_id = $id);';
  String markAll(String column, String from) =>
      'INSERT INTO journal_dirty (account_id) SELECT DISTINCT $column $from '
      'AND $column NOT IN (SELECT account_id FROM journal_dirty);';
  final everyAccount = markAll('id', 'FROM accounts WHERE 1');
  final payeeAccounts = markAll(
    'account_id',
    'FROM transactions WHERE payee_id = OLD.id',
  );
  final triggers = {
    'journal_dirty_transaction_insert':
        'AFTER INSERT ON transactions BEGIN ${mark('NEW.account_id')} END',
    'journal_dirty_transaction_update':
        'AFTER UPDATE ON transactions BEGIN ${mark('OLD.account_id')} '
        '${mark('NEW.account_id')} END',
    'journal_dirty_transaction_delete':
        'AFTER DELETE ON transactions BEGIN ${mark('OLD.account_id')} END',
    'journal_dirty_account_insert':
        'AFTER INSERT ON accounts BEGIN ${mark('NEW.id')} END',
    'journal_dirty_account_update':
        'AFTER UPDATE ON accounts BEGIN ${mark('OLD.id')} END',
    'journal_dirty_account_delete':
        'AFTER DELETE ON accounts BEGIN ${mark('OLD.id')} END',
    'journal_dirty_category_update':
        'AFTER UPDATE ON categories BEGIN $everyAccount END',
    'journal_dirty_category_delete':
        'AFTER DELETE ON categories BEGIN $everyAccount END',
    'journal_dirty_payee_update':
        'AFTER UPDATE ON payees BEGIN $payeeAccounts END',
    'journal_dirty_payee_delete':
        'AFTER DELETE ON payees BEGIN $payeeAccounts END',
  };
  // A balance record moves its account as a transaction does (decision
  // 0027). Older upgrade steps run before its table exists.
  final records = await db
      .customSelect(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' "
        "AND name = 'balance_records'",
      )
      .get();
  if (records.isNotEmpty) {
    triggers.addAll({
      'journal_dirty_balance_record_insert':
          'AFTER INSERT ON balance_records BEGIN ${mark('NEW.account_id')} END',
      'journal_dirty_balance_record_update':
          'AFTER UPDATE ON balance_records BEGIN ${mark('OLD.account_id')} '
          '${mark('NEW.account_id')} END',
      'journal_dirty_balance_record_delete':
          'AFTER DELETE ON balance_records BEGIN ${mark('OLD.account_id')} END',
    });
  }
  for (final MapEntry(key: name, value: body) in triggers.entries) {
    await db.customStatement('CREATE TRIGGER IF NOT EXISTS $name $body');
  }
}

/// The entries and postings one repost adds, written in one batch: a
/// round trip per row took most of a large sync, more so on a phone, where
/// the database runs in its own isolate. Rows go in the order they were
/// added, with the ids the database would have given them one at a time.
class _JournalWrites {
  final _rows = <(JournalEntriesCompanion, List<PostingsCompanion>)>[];

  void post(JournalEntry e, int? rate, DateTime now) => _rows.add((
    JournalEntriesCompanion.insert(
      occurredAt: e.at,
      sourceKind: e.source,
      sourceId: e.sourceId,
      memo: Value(e.memo),
      recordedAt: now,
      accountId: Value(e.accountId),
    ),
    [
      for (final l in e.lines)
        _posting(l.account.key, l.amountMinor, e.currency, rate),
    ],
  ));

  void reverse(_Stored s, DateTime now) => _rows.add((
    JournalEntriesCompanion.insert(
      occurredAt: s.row.occurredAt,
      sourceKind: s.row.sourceKind,
      sourceId: s.row.sourceId,
      memo: Value(s.row.memo),
      reverses: Value(s.row.id),
      recordedAt: now,
      accountId: Value(s.row.accountId),
    ),
    [
      for (final p in s.postings)
        _posting(p.account, -p.amountMinor, p.currency, p.rateMicros),
    ],
  ));

  static PostingsCompanion _posting(
    String account,
    int amountMinor,
    String currency,
    int? rateMicros,
  ) => PostingsCompanion.insert(
    // Filled in by [flush], once the entry's id is known.
    entryId: 0,
    account: account,
    amountMinor: amountMinor,
    currency: currency,
    rateMicros: Value(rateMicros),
  );

  /// Writes everything added, inside the caller's transaction.
  Future<void> flush(AppDatabase db) async {
    if (_rows.isEmpty) return;
    // The id AUTOINCREMENT would give next: past every id ever used.
    final next = await db
        .customSelect(
          'SELECT MAX(COALESCE((SELECT seq FROM sqlite_sequence '
          "WHERE name = 'journal_entries'), 0), "
          'COALESCE((SELECT MAX(id) FROM journal_entries), 0)) + 1 AS next',
          readsFrom: {db.journalEntries},
        )
        .map((row) => row.read<int>('next'))
        .getSingle();
    await db.batch((b) {
      for (final (i, (entry, postings)) in _rows.indexed) {
        final id = next + i;
        b.insert(db.journalEntries, entry.copyWith(id: Value(id)));
        b.insertAll(db.postings, [
          for (final p in postings) p.copyWith(entryId: Value(id)),
        ]);
      }
    });
    _rows.clear();
  }
}

/// A stored live entry, with its postings and their shape for comparing.
class _Stored {
  _Stored(this.row, this.postings, this.shape);

  final JournalEntryRow row;
  final List<Posting> postings;
  final String shape;
}

/// Whether [account] is what one of the space's accounts holds or owes in
/// its own currency: its money, Fuliza owed on it, or money between spaces
/// kept on it (decision 0027).
bool _heldByAnAccount(BookAccount account) => switch (account.kind) {
  BookAccountKind.money ||
  BookAccountKind.fulizaOwed ||
  BookAccountKind.heldForSpace ||
  BookAccountKind.ownersAccount => true,
  _ => false,
};

/// Entries, in [converter]'s base, that keep each account in [held] worth
/// what it holds or owes in another currency at the rates that money came
/// in at: what leaves takes the oldest first, at the rate it came in at.
/// What left counts at the rate of its own day (decision 0014), so the
/// difference, what that money gained or lost in value while the account
/// held it, moves against Currency exchange and every entry still balances.
/// Without this, money that came in at one rate and left at another would
/// leave a balance the account does not hold. [held] has each account's
/// postings in its currency: when, the amount in that currency, and in the
/// base.
List<JournalEntry> _revalued(
  Map<(BookAccount, String), List<(DateTime, int, int)>> held,
  CurrencyConverter converter,
) {
  final out = <JournalEntry>[];
  for (final MapEntry(key: (account, _), value: postings) in held.entries) {
    postings.sort((a, b) => a.$1.compareTo(b.$1));
    // What it holds, oldest first: each amount in its currency and what it
    // was worth in the base when it came.
    final lots = <(int, int)>[];
    var worth = 0;
    var inBase = 0;
    var i = 0;
    while (i < postings.length) {
      // Everything that moved it at one time, netted: a reversal and the
      // entry it reverses, dated alike, cancel out.
      final at = postings[i].$1;
      var minor = 0;
      var baseMinor = 0;
      for (; i < postings.length && postings[i].$1.isAtSameMomentAs(at); i++) {
        minor += postings[i].$2;
        baseMinor += postings[i].$3;
      }
      inBase += baseMinor;
      var left = minor;
      while (left != 0 && lots.isNotEmpty && lots.first.$1.sign != left.sign) {
        final (lot, lotInBase) = lots.first;
        if (lot.abs() <= left.abs()) {
          lots.removeAt(0);
          worth -= lotInBase;
          left += lot;
        } else {
          final taken = (lotInBase * left.abs() / lot.abs()).round();
          lots[0] = (lot + left, lotInBase - taken);
          worth -= taken;
          left = 0;
        }
      }
      if (left != 0) {
        // More left than it held, or more came in: the rest at this rate.
        final rest = left == minor
            ? baseMinor
            : (baseMinor * left / minor).round();
        lots.add((left, rest));
        worth += rest;
      }
      if (worth == inBase) continue;
      out.add(
        JournalEntry(
          source: JournalSource.exchange,
          sourceId: account.id!,
          at: at,
          currency: converter.base,
          accountId: account.id,
          lines: [
            JournalLine(account, worth - inBase),
            JournalLine(BookAccount.currencyExchange, inBase - worth),
          ],
        ),
      );
      inBase = worth;
    }
  }
  return out;
}

/// A comparable form of an entry: its date to the second (as stored), memo,
/// account, rate and postings in a fixed order.
String _shape(
  DateTime at,
  String? memo,
  int? accountId,
  List<(String, int, String)> lines,
  int? rate,
) {
  final sorted = [for (final (a, m, c) in lines) '$a=$m $c']..sort();
  return '${at.millisecondsSinceEpoch ~/ 1000}|${memo ?? ''}|'
      '${accountId ?? ''}|${rate ?? ''}|${sorted.join(',')}';
}

/// Keeps a space database's journal posted as its records change: every
/// write to transactions, payees, categories, accounts or declined
/// transfers, from anywhere in the app, runs a [JournalRepository.sync].
/// Syncs never overlap; changes during one run another after it.
class JournalKeeper {
  JournalKeeper(this._db, {JournalRepository? journal})
    : _journal = journal ?? JournalRepository(_db);

  final AppDatabase _db;
  final JournalRepository _journal;
  StreamSubscription<void>? _changes;
  Future<void>? _running;
  var _again = false;
  var _stopped = false;

  /// Starts following changes. It never opens the database itself, which
  /// must wait for app lock: the first change after it opens syncs what
  /// changed, including what was written while no keeper followed, such as
  /// from another space's screens.
  void start() {
    _changes ??= _db
        .tableUpdates(
          TableUpdateQuery.onAllTables([
            _db.transactions,
            _db.payees,
            _db.categories,
            _db.accounts,
            _db.declinedTransfers,
            _db.balanceRecords,
          ]),
        )
        .listen((_) => poke());
  }

  /// Syncs now, or once more after the sync under way.
  void poke() {
    if (_stopped) return;
    if (_running != null) {
      _again = true;
      return;
    }
    _running = _loop().whenComplete(() => _running = null);
  }

  Future<void> _loop() async {
    do {
      _again = false;
      try {
        await _journal.sync();
      } on Object catch (error) {
        // Best effort: reading the journal syncs again.
        if (kDebugMode) debugPrint('Posting the journal failed: $error');
      }
    } while (_again && !_stopped);
  }

  /// Completes once no sync is running or due.
  Future<void> get idle async {
    while (_running != null) {
      await _running;
    }
  }

  /// Stops following changes and waits for a sync under way.
  Future<void> stop() async {
    _stopped = true;
    await _changes?.cancel();
    _changes = null;
    await idle;
  }
}

final journalRepositoryProvider = Provider<JournalRepository>((ref) {
  final repository = JournalRepository(
    ref.watch(appDatabaseProvider),
    // From the database, not from a provider: see [generation].
    changes: ledgerTableUpdates(ref.watch(appDatabaseProvider)),
  );
  ref.onDispose(repository.dispose);
  return repository;
});

/// The open space's journal balances at one ledger generation (how many
/// changes the ledger has seen), read through one repository (which holds
/// the space's database) with one currency converter. Every provider that
/// reads the journal at that generation shares this one read.
///
/// The repository is part of the key because each space's generation
/// starts at zero: keyed by generation and converter alone, a space opened
/// after another was handed that space's balances once their counts met.
///
/// It depends on nothing that changes: a change to the ledger or to the
/// rates makes a new key rather than invalidating this one while its readers
/// are still computing. The newest key is kept alive, so a reader that is
/// only read (not listened to) still gets its value; older keys are let go
/// once the next one is read and nothing watches them. A key of another
/// repository (another space) is always the newest.
final journalAtGenerationProvider = FutureProvider.autoDispose
    .family<JournalBalances, (int, CurrencyConverter, JournalRepository)>((
      ref,
      key,
    ) {
      final (generation, converter, journal) = key;
      final latest = ref.read(_latestJournalProvider);
      final link = ref.keepAlive();
      final newest = latest.generation;
      if (newest == null ||
          !identical(latest.journal, journal) ||
          generation >= newest) {
        final older = latest.link;
        latest
          ..link = link
          ..generation = generation
          ..journal = journal;
        older?.close();
      } else {
        link.close();
      }
      return journal.read(converter: converter);
    });

/// The newest journal generation read, kept alive until the next.
class _LatestJournal {
  KeepAliveLink? link;
  int? generation;
  JournalRepository? journal;
}

final _latestJournalProvider = Provider<_LatestJournal>(
  (ref) => _LatestJournal(),
);

/// The open space's balances, read from its journal once per change to the
/// ledger and shared by every provider that calls this. Providers that call
/// it watch `ledgerChangesProvider` themselves, so they follow every change.
///
/// Fuliza owed reads as nothing while the space does not show Fuliza (see
/// [FulizaTracking]); the postings are the same either way.
Future<JournalBalances> readJournal(Ref ref) async {
  final journal = ref.watch(journalRepositoryProvider);
  final converter = ref.watch(currencyConverterProvider);
  final tracked = ref.watch(fulizaTrackedProvider.future);
  final db = ref.watch(appDatabaseProvider);
  final balances = await ref.watch(
    journalAtGenerationProvider((journal.generation, converter, journal))
        .future,
  );
  // Looked for at each read, as the journal is read again after each
  // change to the ledger: the first Fuliza message shows Fuliza.
  return balances.withFuliza(shown: await tracked && await fulizaSeenIn(db));
}
