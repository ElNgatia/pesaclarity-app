import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ujumbe/ujumbe.dart' show engineVersion;

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/database/space_databases.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/balance_records_repository.dart';
import '../../../data/repositories/balances_repair.dart';
import '../../../data/repositories/correction_repair.dart';
import '../../../data/repositories/journal_repository.dart';
import '../../../data/repositories/ledger_history.dart';
import '../../../data/repositories/own_moves.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/mpesa_lines.dart';
import '../../../domain/books/book_account.dart';
import '../../../domain/ledger/balance_check.dart';
import '../../../domain/ledger/balances.dart';
import '../../../domain/ledger/bank_balances.dart';
import '../../../domain/ledger/cross_currency_transfers.dart';
import '../../../domain/ledger/fuliza_debt.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/on_hand.dart';
import '../../../domain/ledger/own_transfers.dart';
import '../../../domain/time/calendar.dart';
import '../../accounts/application/institution_catalogue.dart';
import '../../accounts/application/mpesa_lines_providers.dart';
import '../../currency/application/currency_controller.dart';
import '../../goals/application/goals_aside_providers.dart';
import '../../income/application/income_providers.dart';

/// How far back the balance check looks for gaps.
const balanceCheckDays = 90;

/// One account on the Balances screen, in its own currency: its opening,
/// balances and check, as its messages and statements state them.
class AccountBalance {
  const AccountBalance({
    required this.account,
    required this.opening,
    required this.heldMinor,
    required this.walletMinor,
    required this.fulizaOwedMinor,
    required this.inBaseMinor,
    required this.check,
    this.lastCorrection,
    this.state = BalanceState.known,
    this.overdrawn = false,
    this.waiting = const [],
    this.suggested,
    this.stillRightDue = false,
    this.entryCount = 0,
  });

  final Account account;
  final AccountOpening opening;

  /// What it is really worth now: the wallet less Fuliza owed.
  final int heldMinor;
  final int walletMinor;
  final int fulizaOwedMinor;

  /// [heldMinor] in the base currency, as On hand counts it: what the
  /// account holds, each amount at the rates of the day it came in (see
  /// `JournalRepository.entries`). Null when its currency has no rate, so
  /// base totals leave it out.
  final int? inBaseMinor;

  /// Its balance check over the last [balanceCheckDays].
  final AccountCheck check;

  /// The newest balance set by hand, which can be undone.
  final LedgerEntry? lastCorrection;

  /// How much is known of its balance ([balanceState]).
  final BalanceState state;

  /// Nothing anchors it ([isUnanchored]): it shows as unknown, never as
  /// what its entries add up to from zero, and totals leave it out.
  bool get unknown => state == BalanceState.unknown;

  /// Anchored, but some history is missing: "Some history missing".
  bool get incomplete => state == BalanceState.incomplete;

  /// Below zero and known from the bank or the person ([isOverdrawn]).
  final bool overdrawn;

  /// Money sent here from another own account whose bank message has not
  /// come yet ([waitingForBank]), already in [heldMinor].
  final List<LedgerEntry> waiting;

  /// For an unknown balance: the newest message that printed an available
  /// balance ([suggestedBalance]), offered to set; it counts only once
  /// the person confirms it.
  final LedgerEntry? suggested;

  /// Whether to ask if the balance the person set is still right
  /// ([stillRightDue]).
  final bool stillRightDue;

  /// How many of its entries a balance set now works back through.
  final int entryCount;

  bool get isSavings => opening.isSavings;

  /// The account's own balance, as shown on its row: for M-Pesa, the
  /// wallet, which is what M-Pesa's latest message says it holds (never
  /// below zero), as Fuliza owed is a debt of its own; elsewhere
  /// [heldMinor]. Totals still take Fuliza owed off ([heldMinor]).
  int get shownMinor => opening.canOweFuliza ? walletMinor : heldMinor;
}

/// Every account in the space with its balance and check.
class BalancesOverview {
  const BalancesOverview({
    required this.accounts,
    required this.entries,
    required this.now,
    this.records = const [],
  });

  /// What payments switched to other spaces left on these accounts
  /// (decision 0027): balances walk them with [entries], so each reported
  /// balance still adds up, but no screen lists them.
  final List<LedgerEntry> records;

  /// Day-to-day accounts first, then savings, each by name.
  final List<AccountBalance> accounts;

  /// The entries the balances were worked out from, for the gap screens.
  final List<LedgerEntry> entries;
  final DateTime now;

  List<AccountBalance> get dayToDay => [
    for (final a in accounts)
      if (!a.isSavings) a,
  ];

  List<AccountBalance> get savings => [
    for (final a in accounts)
      if (a.isSavings) a,
  ];

  /// Banks whose balance is unknown until the person sets it
  /// ([AccountBalance.unknown]), left out of [totalMinor].
  List<AccountBalance> get unknown => [
    for (final a in accounts)
      if (a.unknown && !a.account.hidden) a,
  ];

  /// The first account whose set balance is due a "Still right?".
  AccountBalance? get stillRight =>
      accounts.where((a) => a.stillRightDue && !a.account.hidden).firstOrNull;

  /// Money in waiting for its bank's message, on every account.
  List<(AccountBalance, LedgerEntry)> get waiting => [
    for (final a in accounts)
      for (final e in a.waiting) (a, e),
  ];

  /// Accounts with a gap to look at.
  List<AccountBalance> get needALook => [
    for (final a in accounts)
      if (a.check.needsALook) a,
  ];

  /// Accounts whose latest reported balance does not add up.
  List<AccountBalance> get off => [
    for (final a in accounts)
      if (a.check.status == BalanceStatus.off) a,
  ];

  int get matchingCount =>
      accounts.where((a) => a.check.status == BalanceStatus.matches).length;

  /// Accounts no message reports a balance for, such as cash and savings,
  /// so there is nothing to check them against.
  int get noMessagesCount => accounts
      .where(
        (a) =>
            a.check.status == BalanceStatus.countAgain ||
            a.check.status == BalanceStatus.notReported,
      )
      .length;

  /// Cash accounts that count on hand and hold less than nothing: more was
  /// put in at agents than the records took out, so the person should set
  /// what they have.
  List<AccountBalance> get cashBelowZero => [
    for (final a in accounts)
      if (a.account.type == AccountType.cash && !a.isSavings && a.heldMinor < 0)
        a,
  ];

  /// What the day-to-day accounts are worth, in the base currency: savings
  /// are left out, as On hand leaves them out, and so is an account whose
  /// currency has no rate, or whose balance is unknown.
  int totalMinor(String base) => accounts
      .where((a) => !a.isSavings && !a.unknown)
      .fold(
        0,
        (sum, a) =>
            sum +
            (a.opening.currency == base ? a.heldMinor : a.inBaseMinor ?? 0),
      );

  AccountBalance? byId(int id) =>
      accounts.where((a) => a.account.id == id).firstOrNull;
}

/// The open space's accounts of M-Pesa lines the person stopped tracking
/// ("Don't track this line"): their balance leaves every total, wherever
/// it is shown, though the account and its past records stay.
final untrackedAccountIdsProvider = FutureProvider<Set<int>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final accounts = await ref.watch(accountsRepositoryProvider).all();
  // Only line accounts can be untracked: without one, the lines kept in
  // Personal need not be read.
  if (!accounts.any((a) => lineOfReference(a.reference) != null)) {
    return const {};
  }
  final lines = await ref.watch(mpesaLinesProvider.future);
  if (!lines.split) return const {};
  return untrackedAccountIds(lines, accounts);
});

/// The ids of [accounts] that are lines of [lines] no longer tracked.
Set<int> untrackedAccountIds(MpesaLines lines, Iterable<Account> accounts) => {
  for (final a in accounts)
    if (lineOfReference(a.reference) case final id?)
      if (lines.line(id) case final line? when !line.tracked) a.id,
};

/// Every account with its balance, Fuliza owed and balance check. A line
/// no longer tracked is left out (see [untrackedAccountIdsProvider]).
///
/// Each account is walked, checked and shown in its own currency. One in
/// another currency than the base, read in the base with each amount at
/// the rate of its own day, fails checks that add up: USD 1,000 in at 130
/// and USD 10 out at 140 is KES 128,600, but the bank's USD 990 at 140 is
/// KES 138,600, a gap that is not there. Its worth in the base
/// ([AccountBalance.inBaseMinor]) is what totals add.
final balancesOverviewProvider = FutureProvider<BalancesOverview>((ref) async {
  ref.watch(ledgerChangesProvider);
  final now = ref.watch(clockProvider)();
  final repository = ref.watch(accountsRepositoryProvider);
  final untracked = await ref.watch(untrackedAccountIdsProvider.future);
  final rows = [
    for (final row in await repository.all())
      if (!untracked.contains(row.id)) row,
  ];
  final openings = {for (final o in await repository.openings()) o.id: o};
  var from = now;
  for (final o in openings.values) {
    if (o.openingDate.isBefore(from)) from = o.openingDate;
  }
  var entries = await readLedgerHistory(
    ref,
    from: from,
    to: now.add(const Duration(seconds: 1)),
  );
  final records = await BalanceRecordsReader(ref.watch(appDatabaseProvider))
      .ledgerEntries();
  final checkFrom = now.subtract(const Duration(days: balanceCheckDays));
  final journal = await readJournal(ref);
  final at = now.add(const Duration(seconds: 1));

  // Accounts in another currency than the base, read in their own. The
  // converter is the one the journal was just read with.
  final converter = ref.watch(currencyConverterProvider);
  final db = ref.watch(appDatabaseProvider);
  final apart = {
    for (final row in rows)
      if (row.currency != converter.base) row.id,
  };
  final own = <int, AccountOpening>{};
  var ownBalances = const <(BookAccount, String), int>{};
  if (apart.isNotEmpty) {
    for (final o in await DriftAccountsRepository(db).openings()) {
      if (apart.contains(o.id)) own[o.id] = o;
    }
    entries =
        [
          for (final e in entries)
            if (!apart.contains(e.accountId)) e,
          ...await DriftTransactionsRepository(
            db,
            converter: converter,
            inAccountCurrency: true,
          ).ledgerEntries(from: from, to: at, accountIds: apart),
        ]..sort((a, b) {
          final byTime = a.occurredAt.compareTo(b.occurredAt);
          return byTime != 0 ? byTime : a.id.compareTo(b.id);
        });
    // As stored, in each account's currency: synced by the read above.
    ownBalances = await ref.watch(journalRepositoryProvider).balances(at: at);
  }
  final walked = records.isEmpty ? entries : [...entries, ...records];
  // Messages from each institution's senders still waiting to be read.
  final unread = <String, List<DateTime>>{};
  for (final item in await (db.select(
    db.reviewItems,
  )..where((r) => r.resolvedAt.isNull())).get()) {
    (unread[item.institutionId] ??= []).add(item.receivedAt);
  }

  final list = <AccountBalance>[];
  for (final row in rows) {
    final baseOpening = openings[row.id];
    if (baseOpening == null) continue;
    final opening = own[row.id] ?? baseOpening;
    final check = checkAccount(opening, walked);
    final gaps = [
      for (final g in check.gaps)
        if (g.to.occurredAt.isAfter(checkFrom)) g,
    ];
    // Any gap still open in the window is worth a look, not only the
    // newest balance's: a payment counted twice skews spending too.
    final recent = AccountCheck(
      account: check.account,
      status: gaps.isNotEmpty
          ? BalanceStatus.off
          : check.status == BalanceStatus.off
          ? BalanceStatus.matches
          : check.status,
      gaps: gaps,
      lastReported: check.lastReported,
      lastCounted: check.lastCounted,
    );
    final int wallet;
    final int owed;
    if (own.containsKey(row.id)) {
      int ownBalance(BookAccount a) => ownBalances[(a, opening.currency)] ?? 0;
      wallet = ownBalance(BookAccount.money(row.id));
      owed = opening.canOweFuliza && journal.fulizaShown
          ? ownBalance(BookAccount.fulizaOwed(row.id))
          : 0;
    } else {
      wallet = journal.walletAt(opening, at: at);
      owed = journal.fulizaOwedAt(opening, at: at);
    }
    final waiting = waitingForBank(opening, walked);
    final waitingMinor = waiting.fold(0, (sum, e) => sum + e.amountMinor);
    list.add(
      AccountBalance(
        account: row,
        opening: opening,
        heldMinor: wallet - owed + waitingMinor,
        walletMinor: wallet + waitingMinor,
        fulizaOwedMinor: owed,
        inBaseMinor: baseOpening.currency == converter.base
            ? journal.heldAt(baseOpening, at: at) + waitingMinor
            : null,
        check: recent,
        state: balanceState(
          opening,
          walked,
          unresolvedGap: recent.status == BalanceStatus.off,
          unreadSince: unread[row.institutionId] ?? const [],
        ),
        overdrawn: isOverdrawn(opening, walked, wallet - owed + waitingMinor),
        waiting: waiting,
        suggested: suggestedBalance(opening, walked),
        stillRightDue: stillRightDue(opening, walked, now),
        entryCount: walked
            .where((e) => e.accountId == row.id && !e.isCorrection)
            .length,
        lastCorrection: entries
            .where(
              (e) =>
                  e.accountId == row.id &&
                  e.isCorrection &&
                  e.balanceAfterMinor != null,
            )
            .lastOrNull,
      ),
    );
  }
  // The main M-Pesa line's balance shows first among the lines, then the
  // second's.
  final lines = ref.watch(mpesaLinesProvider).value ?? MpesaLines.empty;
  list.sort((a, b) {
    final bySavings = (a.isSavings ? 1 : 0).compareTo(b.isSavings ? 1 : 0);
    if (bySavings != 0) return bySavings;
    final byName = a.account.name.toLowerCase().compareTo(
      b.account.name.toLowerCase(),
    );
    return byName != 0
        ? byName
        : lines
              .rankOf(a.account.reference)
              .compareTo(lines.rankOf(b.account.reference));
  });
  return BalancesOverview(
    accounts: list,
    entries: entries,
    now: now,
    records: records,
  );
});

/// What M-Pesa's balances show Fuliza did with no message of its own, by
/// the entry whose balance shows it, for Activity.
/// Empty while the space does not show Fuliza.
final fulizaAutoProvider = FutureProvider<Map<int, FulizaAuto>>((ref) async {
  final overview = await ref.watch(balancesOverviewProvider.future);
  if (!(await readJournal(ref)).fulizaShown) return const {};
  return {
    for (final a in overview.accounts)
      if (a.opening.canOweFuliza)
        for (final auto in WalletWalk.of(a.opening, [
          ...overview.entries,
          ...overview.records,
        ]).fuliza.auto)
          auto.entry.id: auto,
  };
});

/// Day-to-day money at the start of today, for Home's On hand and its
/// breakdown. Null without day-to-day accounts.
final onHandProvider = FutureProvider<OnHand?>((ref) async {
  ref.watch(ledgerChangesProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final untracked = await ref.watch(untrackedAccountIdsProvider.future);
  final accounts = [
    for (final a in await ref.watch(accountsRepositoryProvider).openings())
      if (!a.isSavings && !untracked.contains(a.id)) a,
  ];
  if (accounts.isEmpty) return null;
  var from = today.startInstant;
  for (final a in accounts) {
    if (a.openingDate.isBefore(from)) from = a.openingDate;
  }
  final entries = await readLedgerHistory(
    ref,
    from: from,
    to: today.addDays(1).startInstant,
  );
  final fund = await ref.watch(rainyDayFundProvider.future);
  final goals = await ref.watch(goalsAsideProvider.future);
  return OnHand.at(
    accounts,
    entries,
    balances: await readJournal(ref),
    today: today,
    rainyDayMinor: fund.balanceMinor,
    goalsKeptMinor: goals.totalMinor,
  );
});

/// Pairs own transfers over the whole history once after each update that
/// changed how they pair: version 1 started pairing them, version 2 pairs
/// them across currencies. Safe to run again: only unpaired entries pair.
///
/// First, once per space and again whenever the message readers change,
/// puts right what earlier versions counted twice, within the space and
/// with the other spaces, and matches own transfers over the whole history
/// (see [repairBalancesOnce]; decision 0030).
final pairHistoryOnceProvider = FutureProvider<void>((ref) async {
  const key = 'ledger.ownTransfersPaired';
  const version = 2;
  // Corrections an earlier version recorded between two balances of one
  // minute close their gap.
  await stateSameMinuteCorrectionsOnce(ref.watch(appDatabaseProvider));
  final spaces = ref.watch(spaceDatabasesProvider);
  await repairBalancesOnce(
    ref.watch(appDatabaseProvider),
    readers: ref.watch(readersVersionProvider),
    spaces: (
      here: ref.watch(activeSpaceIdProvider),
      ids: [for (final space in await spaces.listed()) space.id],
      open: spaces.open,
    ),
  );
  final settings = ref.watch(appSettingsRepositoryProvider);
  // The journal is posted again once after an update that changed what a
  // transaction posts: version 1 cancels a payment and the reversal that
  // names it, and counts what a customer paid beyond what they owed as
  // income.
  const postedKey = 'ledger.journalPosted';
  final posted = (await settings.readJson(postedKey))?['version'];
  if (posted is! int || posted < 1) {
    await JournalRepository.markForRebuild(ref.watch(appDatabaseProvider));
    await settings.writeJson(postedKey, {'version': 1});
  }
  final done = (await settings.readJson(key))?['version'];
  if (done is int && done >= version) return;
  await ref.watch(transactionsRepositoryProvider).pairOwnTransfers();
  await settings.writeJson(key, {'version': version});
});

/// The bundled readers' versions (see [readersVersion]): when they change,
/// own transfers are matched again over the whole history.
final readersVersionProvider = Provider<String>(
  (ref) => readersVersion(engineVersion, {
    for (final i in ref.watch(institutionCatalogueProvider))
      i.pack.id: i.pack.version,
  }),
);

/// Own transfers paired by amount and time alone that the person has not
/// answered for, by each side's id: their line asks "Was this a move
/// between your accounts?" (decision 0030, rule 5).
final ownMoveQuestionsProvider = StreamProvider<Map<int, OwnMoveQuestion>>((
  ref,
) async* {
  final db = ref.watch(appDatabaseProvider);
  yield await ownMoveQuestions(db);
  // Answers are kept in the settings.
  await for (final _ in ownMoveTableUpdates(db)) {
    yield await ownMoveQuestions(db);
  }
});

/// Entries that may be the other side of transaction `id`, which happened
/// `at`, best first, for "Was this your own money?".
final transferSuggestionsProvider =
    FutureProvider.family<List<TransferSuggestion>, ({int id, DateTime at})>((
      ref,
      key,
    ) async {
      ref.watch(ledgerChangesProvider);
      final transactions = ref.watch(transactionsRepositoryProvider);
      final (:id, :at) = key;
      final entries = await transactions.ledgerEntries(
        from: at.subtract(waitingTransferWindow),
        to: at.add(waitingTransferWindow),
      );
      final entry = entries.where((e) => e.id == id).firstOrNull;
      if (entry == null) return const [];
      return suggestTransferPartners(
        entry,
        entries,
        declined: await transactions.declinedTransfers(),
      );
    });

/// Entries in another currency that may be the other side of transaction
/// `id`, which happened `at`, best first, for "Was this your own money?":
/// each with the rate the two give (see [suggestCrossCurrencyPartners]).
final crossCurrencySuggestionsProvider =
    FutureProvider.family<List<CrossCurrencyTransfer>, ({int id, DateTime at})>(
      (ref, key) async {
        ref.watch(ledgerChangesProvider);
        final transactions = ref.watch(transactionsRepositoryProvider);
        final converter = ref.watch(currencyConverterProvider);
        final (:id, :at) = key;
        final entries = await transactions.ledgerEntries(
          from: at.subtract(waitingTransferWindow),
          to: at.add(waitingTransferWindow),
        );
        final entry = entries.where((e) => e.id == id).firstOrNull;
        if (entry == null) return const [];
        final accounts = await ref.watch(accountsRepositoryProvider).all();
        return suggestCrossCurrencyPartners(
          entry,
          entries,
          accounts: {
            for (final a in accounts)
              a.id: TransferAccount(
                currency: a.currency,
                reference: a.reference,
                institutionId: a.institutionId,
              ),
          },
          rateOn: dayRatesOf(converter),
          declined: await transactions.declinedTransfers(),
        );
      },
    );

/// What an own transfer typed while checking a message would pair with.
typedef TransferQuery = ({
  int otherAccountId,
  bool otherIsInflow,
  int amountMinor,
  int feeMinor,
  DateTime at,
});

/// The other side already in the ledger for [TransferQuery], if any: the
/// best unpaired entry on the other account, the opposite way, within
/// [waitingTransferWindow].
final transferPartnerProvider =
    FutureProvider.family<LedgerEntry?, TransferQuery>((ref, query) async {
      ref.watch(ledgerChangesProvider);
      final transactions = ref.watch(transactionsRepositoryProvider);
      final entries = await transactions.ledgerEntries(
        from: query.at.subtract(waitingTransferWindow),
        to: query.at.add(waitingTransferWindow),
      );
      final other = entries.where((e) => e.accountId == query.otherAccountId);
      if (other.isEmpty) return null;
      final probe = LedgerEntry(
        id: -1,
        accountId: -1,
        occurredAt: query.at,
        amountMinor: query.amountMinor,
        direction: query.otherIsInflow
            ? TransactionDirection.outflow
            : TransactionDirection.inflow,
        kind: TransactionKind.bank,
        currency: other.first.currency,
        feeMinor: query.otherIsInflow ? query.feeMinor : 0,
      );
      final found = suggestTransferPartners(
        probe,
        other,
        declined: await transactions.declinedTransfers(),
        limit: 1,
      );
      return found.isEmpty ? null : found.first.partner;
    });
