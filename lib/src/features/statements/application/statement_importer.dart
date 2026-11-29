import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../../core/money/exchange_rates.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/own_moves.dart' show readLinePhones;
import '../../../data/repositories/statement_imports_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/account_reference.dart';
import '../../../domain/accounts/mpesa_family.dart' show isPochiReference;
import '../../../domain/accounts/mpesa_lines.dart' show lineOfReference;
import '../../../domain/books/book_account.dart';
import '../../../domain/books/journal.dart';
import '../../../domain/ledger/balances.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/statements/reconciliation.dart';
import '../../../domain/statements/statement_dedupe.dart';
import '../../../domain/statements/statement_type.dart';
import '../../../domain/time/calendar.dart';
import '../../accounts/domain/institution.dart';
import '../../currency/application/currency_controller.dart';
import '../../sms/application/transaction_mapping.dart';
import '../data/pdf_text_extractor.dart';

/// What an import did, or what an earlier import of the same file did.
@immutable
class StatementImportSummary {
  const StatementImportSummary({
    required this.institutionName,
    required this.firstDay,
    required this.lastDay,
    required this.transactionCount,
    required this.addedCount,
    required this.duplicateCount,
    required this.unreadCount,
    required this.closingBalanceMinor,
    required this.gapMinor,
    required this.importedAt,
  });

  factory StatementImportSummary.fromRecord(
    Import record, {
    required String institutionName,
  }) => StatementImportSummary(
    institutionName: institutionName,
    firstDay: _dayOf(record.periodStart),
    lastDay: _dayOf(record.periodEnd),
    transactionCount: record.transactionCount,
    addedCount: record.addedCount,
    duplicateCount: record.duplicateCount,
    unreadCount: record.unreadCount,
    closingBalanceMinor: record.closingBalanceMinor,
    gapMinor: record.reconciliationGapMinor ?? 0,
    importedAt: record.importedAt,
  );

  final String institutionName;

  /// First and last days of the statement period.
  final CalendarDate firstDay;
  final CalendarDate lastDay;

  /// Transactions read from the statement.
  final int transactionCount;

  /// New to the ledger.
  final int addedCount;

  /// Already captured from SMS.
  final int duplicateCount;

  /// Lines that could not be read, plus balances that did not follow.
  final int unreadCount;
  final int? closingBalanceMinor;

  /// Statement closing balance minus the ledger's; zero when it reconciles.
  final int gapMinor;
  final DateTime importedAt;

  bool get reconciles => gapMinor == 0;
}

/// The result of trying to import a statement file.
sealed class StatementImportOutcome {
  const StatementImportOutcome();
}

/// The statement was read and its transactions added.
final class StatementImported extends StatementImportOutcome {
  const StatementImported(this.summary);

  final StatementImportSummary summary;
}

/// The same file was imported before; nothing was added.
final class StatementAlreadyImported extends StatementImportOutcome {
  const StatementAlreadyImported(this.summary);

  final StatementImportSummary summary;
}

/// The PDF is encrypted; [wrongPassword] when a password was tried.
final class StatementNeedsPassword extends StatementImportOutcome {
  const StatementNeedsPassword({required this.wrongPassword});

  final bool wrongPassword;
}

/// A PDF with no text on any page, such as a scanned or photographed
/// statement.
final class StatementHasNoText extends StatementImportOutcome {
  const StatementHasNoText();
}

/// A bank statement whose reader is not built yet.
final class StatementComingSoon extends StatementImportOutcome {
  const StatementComingSoon(this.bankName);

  final String bankName;
}

/// The file is not a statement the app recognises, or holds no
/// transactions it could read.
final class StatementNotRead extends StatementImportOutcome {
  const StatementNotRead({required this.isPdf});

  /// False when the file could not be opened as a PDF at all.
  final bool isPdf;
}

/// A statement read with its statement pack, as plain values that can
/// cross isolates.
@immutable
class StatementRead {
  const StatementRead({
    required this.institutionId,
    required this.periodStart,
    required this.periodEnd,
    required this.transactions,
    required this.openingBalanceMinor,
    required this.closingBalanceMinor,
    required this.unreadCount,
    this.datesOnly = false,
    this.utcOffset = Duration.zero,
    this.accountNumber,
  });

  /// The number of the account the statement is for, as its first page
  /// prints it: an M-Pesa statement's "Mobile Number", a bank's "Account
  /// Number". Null when it prints none.
  final String? accountNumber;

  /// Whether rows print only a date, no time, so each falls at midnight.
  final bool datesOnly;

  /// The offset of the statement's printed dates and times.
  final Duration utcOffset;

  /// The institution's id, e.g. `mpesa`.
  final String institutionId;

  /// First and last day of the period, at midnight UTC, if printed.
  final DateTime? periodStart, periodEnd;

  /// Completed rows, oldest first.
  final List<ParsedTransaction> transactions;
  final int? openingBalanceMinor, closingBalanceMinor;

  /// Rows that could not be read, plus balances that did not follow, plus
  /// one when the rows do not start or end at the summary's balances.
  final int unreadCount;
}

/// Finds the statement pack for [pages] and reads them, or returns null
/// when no pack recognises the statement.
typedef StatementReadBatch = Future<StatementRead?> Function(
  List<StatementPage> pages,
);

/// Reads on a background isolate so a long statement never blocks the UI.
Future<StatementRead?> readStatementInBackground(List<StatementPage> pages) =>
    Isolate.run(() => readStatement(pages));

/// Reads [pages] with the bundled statement packs, on the calling isolate.
StatementRead? readStatement(List<StatementPage> pages) {
  final pack = detectStatementPack(pages, loadBundledStatementPacks());
  if (pack == null) return null;
  final read = StatementReader(pack).read(pages);
  return StatementRead(
    institutionId: pack.institution,
    periodStart: read.periodStart,
    periodEnd: read.periodEnd,
    transactions: read.transactions,
    openingBalanceMinor: read.openingBalanceMinor,
    closingBalanceMinor: read.closingBalanceMinor,
    unreadCount:
        read.unreadLines.length +
        read.balanceBreaks.length +
        (read.matchesSummary ? 0 : 1),
    datesOnly: !pack.hasTimes,
    utcOffset: pack.utcOffset,
    accountNumber: pages.isEmpty
        ? null
        : printedAccountNumber(pages.first.text),
  );
}

/// The account number a statement's first page [text] prints after
/// "Mobile Number" or "Account Number", such as `0700 000 000`.
String? printedAccountNumber(String text) => RegExp(
  r'(?:Mobile|Account)\s+(?:Number|No\.?)\s*:?\s*([0-9][0-9 *xX]{4,}[0-9])',
  caseSensitive: false,
).firstMatch(text)?.group(1)?.trim();

/// Imports statement PDFs: reads them on the phone, adds the transactions
/// SMS missed, and checks the ledger against the closing balance.
class StatementImporter {
  StatementImporter({
    required this._extractor,
    required this._read,
    required this._accounts,
    required this._transactions,
    required this._imports,
    required this._institutions,
    required this._now,
    this._converter,
    Future<Map<String, String>> Function()? linePhones,
  }) : _linePhones = linePhones ?? (() async => const {});

  final PdfTextExtractor _extractor;
  final StatementReadBatch _read;
  final AccountsRepository _accounts;
  final TransactionsRepository _transactions;
  final StatementImportsRepository _imports;
  final List<Institution> _institutions;
  final DateTime Function() _now;

  /// The numbers the person typed for their M-Pesa lines, by line id.
  final Future<Map<String, String>> Function() _linePhones;

  /// Reads a payment its message gave in another currency than the
  /// statement's, such as a card payment abroad, in the statement's, to
  /// find its line. Without it such a payment matches no line.
  final CurrencyConverter? _converter;

  /// SHA-256 of [bytes], which identifies a statement file.
  static String hashOf(Uint8List bytes) => sha256.convert(bytes).toString();

  /// Imports the PDF [bytes]. [password], for an encrypted PDF, goes
  /// straight to the PDF engine and is not kept.
  Future<StatementImportOutcome> importPdf(
    Uint8List bytes, {
    String? password,
  }) async {
    final fileHash = hashOf(bytes);
    final earlier = await _imports.findByHash(fileHash);
    if (earlier != null) {
      return StatementAlreadyImported(_summaryOf(earlier));
    }
    final List<StatementPage> pages;
    try {
      pages = await _extractor.extractPages(bytes, password: password);
    } on PdfPasswordRequired {
      return const StatementNeedsPassword(wrongPassword: false);
    } on PdfWrongPassword {
      return const StatementNeedsPassword(wrongPassword: true);
    } on PdfUnreadable {
      return const StatementNotRead(isPdf: false);
    }
    if (pages.every((page) => page.words.isEmpty)) {
      return const StatementHasNoText();
    }
    return importPages(pages, fileHash: fileHash);
  }

  /// Imports the statement [pages] extracted from the file with [fileHash].
  Future<StatementImportOutcome> importPages(
    List<StatementPage> pages, {
    required String fileHash,
  }) async {
    final read = await _read(pages);
    if (read != null) return _importRead(read, fileHash);
    // No statement pack reads it yet: name the bank if the header does.
    final firstPage = pages.isEmpty ? '' : pages.first.text;
    return switch (detectStatementType(firstPage)) {
      BankStatementType(:final bankName) => StatementComingSoon(bankName),
      _ => const StatementNotRead(isPdf: true),
    };
  }

  Future<StatementImportOutcome> _importRead(
    StatementRead statement,
    String fileHash,
  ) async {
    final parsed = statement.transactions;
    final opening = statement.openingBalanceMinor;
    final closing = statement.closingBalanceMinor;
    if (parsed.isEmpty || opening == null || closing == null) {
      return const StatementNotRead(isPdf: true);
    }

    // Rows with only a date fall at midnight where the statement prints
    // them, which is another day in other time zones: read their days, and
    // the period's bounds, at the statement's offset.
    final offset = statement.utcOffset;
    CalendarDate dayOf(DateTime time) => statement.datesOnly
        ? CalendarDate.of(time, offset)
        : CalendarDate.local(time);
    DateTime startOf(CalendarDate day) =>
        statement.datesOnly ? day.startInstantAt(offset) : day.startInstant;

    final firstDay = _earlier(statement.periodStart, dayOf(parsed.first.time));
    final lastDay = _later(statement.periodEnd, dayOf(parsed.last.time));
    final from = startOf(firstDay);
    final to = startOf(lastDay.addDays(1));
    // SMS times are when the money moved; a date-only row may be any time
    // of its day.
    final margin = statement.datesOnly
        ? const Duration(days: 1)
        : defaultDedupeWindow;

    final institutionId = statement.institutionId;
    final institution = _institution(institutionId);
    if (institution == null) return const StatementNotRead(isPdf: true);
    final accountId =
        await _accountOf(
          statement,
          institutionId,
          from: from.subtract(margin),
          to: to.add(margin),
        ) ??
        await _accounts.accountForInstitution(
          institutionId,
          name: institution.name,
          type: institution.type,
          openingDate: from,
          currency: parsed.first.currency,
        );

    final nearby = await _imports.transactionsBetween(
      accountId,
      from: from.subtract(margin),
      to: to.add(margin),
    );
    final currency = parsed.first.currency;
    final foreign = _inCurrencyOf(nearby, currency, _converter);
    final matches = matchStatementLines(
      [
        for (final p in parsed)
          _fieldsOfParsed(p, dayOnly: statement.datesOnly),
      ],
      [
        for (final t in nearby)
          LedgerCandidate(t.id, _fieldsOfRecord(t, foreign[t.id])),
      ],
      dayOffset: statement.utcOffset,
    );
    final took = await _keepWhatLinesTook(parsed, matches, nearby, foreign);
    await _fillMissingFees(parsed, matches, nearby, dayOf);
    await _keepBalances(parsed, matches, nearby);
    final byId = {for (final t in nearby) t.id: t};
    // A line with only a date goes after the lines its statement lists
    // before it that day, as messages brought them, not at midnight ahead
    // of them: the balance it prints is after theirs.
    final at = <int, DateTime>{};
    if (statement.datesOnly) {
      DateTime? last;
      CalendarDate? day;
      for (var i = 0; i < parsed.length; i++) {
        final today = dayOf(parsed[i].time);
        if (today != day) (day, last) = (today, null);
        final record = byId[matches[i]];
        if (record != null) {
          if (last == null || record.occurredAt.isAfter(last)) {
            last = record.occurredAt;
          }
          continue;
        }
        final after = last?.add(const Duration(seconds: 1));
        final end = startOf(today.addDays(1));
        final time =
            after != null &&
                after.isBefore(end) &&
                after.isAfter(parsed[i].time)
            ? after
            : parsed[i].time;
        at[i] = last = time;
      }
    }
    final added = await _transactions.addNew([
      for (var i = 0; i < parsed.length; i++)
        if (matches[i] == null)
          switch (transactionFromParsed(
            parsed[i],
            accountId: accountId,
          ).copyWith(source: const Value(TransactionSource.statement))) {
            final row when at[i] != null => row.copyWith(
              occurredAt: Value(at[i]!),
            ),
            final row => row,
          },
    ]);
    await _imports.openEarlier(accountId, balanceMinor: opening, at: from);

    // "Matches" when what Balances will show at the statement's end is its
    // closing balance, and the lines add up to it from its opening one: a
    // line the text lost shows as a gap even when the balances around it
    // came through.
    // A payment in another currency, such as a card payment abroad, moves
    // the account by what its line says it took, else by what it is at the
    // rate the person got or the rates of its day.
    final inAccount = {
      ..._inCurrencyOf(
        await _imports.transactionsBetween(
          accountId,
          from: DateTime.utc(1970),
          to: to,
        ),
        currency,
        _converter,
      ),
      ...took,
    };
    final (:shown, :moved) = await _whatBalancesShow(
      accountId,
      from: from,
      to: to,
      inAccount: inAccount,
    );
    final reconciliation = Reconciliation(
      openingBalanceMinor: opening,
      closingBalanceMinor: closing,
      ledgerClosingMinor: shown != closing ? shown : opening + moved,
    );

    final unread = statement.unreadCount;
    final now = _now();
    await _imports.record(
      ImportsCompanion.insert(
        accountId: accountId,
        fileHash: fileHash,
        periodStart: _utcMidnight(firstDay),
        periodEnd: _utcMidnight(lastDay),
        importedAt: now,
        closingBalanceMinor: Value(closing),
        reconciliationGapMinor: Value(reconciliation.gapMinor),
        institutionId: Value(institutionId),
        openingBalanceMinor: Value(opening),
        transactionCount: Value(parsed.length),
        addedCount: Value(added),
        duplicateCount: Value(parsed.length - added),
        unreadCount: Value(unread),
        result: Value(reconciliation.result),
      ),
    );
    return StatementImported(
      StatementImportSummary(
        institutionName: institution.name,
        firstDay: firstDay,
        lastDay: lastDay,
        transactionCount: parsed.length,
        addedCount: added,
        duplicateCount: parsed.length - added,
        unreadCount: unread,
        closingBalanceMinor: closing,
        gapMinor: reconciliation.gapMinor,
        importedAt: now,
      ),
    );
  }

  /// Gives each SMS transaction a statement row duplicates the charge the
  /// statement folds into the row, when the SMS gave none, so the ledger
  /// counts it. A charge with an SMS of its own (an unmatched debit of the
  /// same amount that day) is left alone.
  Future<void> _fillMissingFees(
    List<ParsedTransaction> parsed,
    List<int?> matches,
    List<TransactionRecord> nearby,
    CalendarDate Function(DateTime) dayOf,
  ) async {
    final byId = {for (final t in nearby) t.id: t};
    final used = {for (final id in matches) ?id};
    for (var i = 0; i < parsed.length; i++) {
      final record = byId[matches[i]];
      final fee = parsed[i].feeMinor ?? 0;
      if (record == null || fee <= 0 || record.feeMinor != 0) continue;
      final feeMinor = inCurrencyMinor(fee, parsed[i].currency);
      final day = dayOf(parsed[i].time);
      final ownMessage = nearby
          .where(
            (t) =>
                !used.contains(t.id) &&
                t.direction == TransactionDirection.outflow &&
                t.amountMinor == feeMinor &&
                dayOf(t.occurredAt) == day,
          )
          .firstOrNull;
      if (ownMessage != null) {
        used.add(ownMessage.id);
        continue;
      }
      await _imports.fillMissingFee(record.id, feeMinor);
    }
  }

  /// The account [statement] is for when its institution has more than one
  /// in its currency, such as two M-Pesa lines: the one whose number the
  /// statement prints, else the only one holding payments it lists. Null
  /// when that does not tell, and the first is taken, as before.
  Future<int?> _accountOf(
    StatementRead statement,
    String institutionId, {
    required DateTime from,
    required DateTime to,
  }) async {
    final currency = statement.transactions.first.currency;
    final accounts = [
      for (final a in await _accounts.all())
        if (a.institutionId == institutionId &&
            a.currency == currency &&
            a.familyOf == null &&
            !isPochiReference(a.reference))
          a,
    ];
    if (accounts.length < 2) return null;
    final printed = AccountReference.tryParse(
      _phoneDigits(statement.accountNumber),
    );
    if (printed != null) {
      final phones = await _linePhones();
      final numbered = [
        for (final a in accounts)
          if (AccountReference.tryParse(
                _phoneDigits(switch (lineOfReference(a.reference)) {
                  final line? => phones[line],
                  null => a.reference,
                }),
              )?.sameAs(printed) ??
              false)
            a,
      ];
      if (numbered.length == 1) return numbered.single.id;
    }
    // A line holds a payment the statement lists when its code, way and
    // amount are a line's: the other side of money sent between the two
    // lines prints the same code.
    String code(String receipt) => receipt.trim().toUpperCase();
    final listed = {
      for (final p in statement.transactions)
        if (p.receipt case final r? when r.trim().isNotEmpty)
          (
            code(r),
            transactionDirectionFor(p.direction),
            inCurrencyMinor(p.amountMinor, p.currency),
          ),
    };
    final holding = [
      for (final a in accounts)
        if ((await _imports.transactionsBetween(a.id, from: from, to: to)).any(
          (t) =>
              t.receiptNo != null &&
              listed.contains((code(t.receiptNo!), t.direction, t.amountMinor)),
        ))
          a,
    ];
    return holding.length == 1 ? holding.single.id : null;
  }

  /// Gives each transaction a statement line matched the balance the line
  /// prints: a checkpoint, as the line would have been. The statement's
  /// stands over the message's, which a bank prints before a charge it
  /// takes later, and which some messages leave out.
  Future<void> _keepBalances(
    List<ParsedTransaction> parsed,
    List<int?> matches,
    List<TransactionRecord> nearby,
  ) async {
    final byId = {for (final t in nearby) t.id: t};
    for (var i = 0; i < parsed.length; i++) {
      final record = byId[matches[i]];
      final balance = parsed[i].balanceMinor;
      if (record == null || balance == null) continue;
      // Another transaction's balance, such as the Fuliza line's that
      // prints the payment's code. A Fuliza draw's line prints the balance
      // between it and the payment it paid for, which the messages can
      // place the other way round: that payment's line says where they end.
      if (record.currency != parsed[i].currency ||
          record.direction != transactionDirectionFor(parsed[i].direction) ||
          record.kind == TransactionKind.fulizaDraw) {
        continue;
      }
      final minor = inCurrencyMinor(balance, parsed[i].currency);
      if (record.balanceAfterMinor == minor) continue;
      await _imports.keepBalance(record.id, minor);
    }
  }

  /// What Balances shows [accountId] holds just before [to], and what its
  /// transactions from [from] moved it by: its own transactions walked from
  /// its opening balance, with Fuliza and reported balances as the journal
  /// counts them (a Fuliza access fee is owed, not taken from M-Pesa). One
  /// that moved in another currency, such as a card payment abroad, moves
  /// it by [inAccount], what it is in the account's currency, by id.
  Future<({int shown, int moved})> _whatBalancesShow(
    int accountId, {
    required DateTime from,
    required DateTime to,
    Map<int, int> inAccount = const {},
  }) async {
    final opening = (await _accounts.openings()).firstWhere(
      (a) => a.id == accountId,
    );
    final records = await _imports.transactionsBetween(
      accountId,
      from: opening.openingDate,
      to: to,
    );
    final entries = [
      for (final r in records)
        _walkEntryOf(r, inAccount[r.id], opening.currency),
    ];
    final walk = WalletWalk.of(opening, entries);
    var moved = 0;
    for (final e in walk.entries) {
      if (e.occurredAt.isBefore(from)) continue;
      moved += walk.change(e) + walk.fundedBy(e);
    }
    final journal = postJournal(
      accounts: [opening],
      history: entries,
      categories: const {},
    );
    return (
      shown: journalBalance(
        journal,
        BookAccount.money(accountId),
        currency: opening.currency,
        at: to,
      ),
      moved: moved,
    );
  }

  /// What each line [matches] gives a payment in another currency
  /// ([foreign], such as a card payment abroad) says it took from the
  /// account, by the payment's id. A payment with no rate the person got
  /// takes the line's as one ([rateGotFrom]), as the account's own debit
  /// message would give it, so it moves the account by what the bank took.
  Future<Map<int, int>> _keepWhatLinesTook(
    List<ParsedTransaction> parsed,
    List<int?> matches,
    List<TransactionRecord> nearby,
    Map<int, int> foreign,
  ) async {
    final byId = {for (final t in nearby) t.id: t};
    final took = <int, int>{};
    for (final (i, id) in matches.indexed) {
      final record = byId[id];
      if (record == null || !foreign.containsKey(record.id)) continue;
      final line = parsed[i];
      final minor = took[record.id] = inCurrencyMinor(
        line.amountMinor,
        line.currency,
      );
      if (record.fxRateMicros != null) continue;
      final rate = rateGotFrom(
        record,
        minor,
        line.currency,
        atDayRates: foreign[record.id],
      );
      if (rate == null) continue;
      await _transactions.setRateGot(
        record.id,
        currency: line.currency,
        rate: rate,
      );
    }
    return took;
  }

  StatementImportSummary _summaryOf(Import record) {
    final id = record.institutionId;
    return StatementImportSummary.fromRecord(
      record,
      institutionName:
          (id == null ? null : _institution(id)?.name) ?? 'the statement',
    );
  }

  Institution? _institution(String id) {
    for (final i in _institutions) {
      if (i.id == id) return i;
    }
    return null;
  }
}

/// [date] (a UTC midnight, as ujumbe gives statement dates) as a calendar
/// date, or [fallback] when it is later or missing.
CalendarDate _earlier(DateTime? date, CalendarDate fallback) {
  if (date == null) return fallback;
  final day = CalendarDate(date.year, date.month, date.day);
  return day.isBefore(fallback) ? day : fallback;
}

CalendarDate _later(DateTime? date, CalendarDate fallback) {
  if (date == null) return fallback;
  final day = CalendarDate(date.year, date.month, date.day);
  return day.isAfter(fallback) ? day : fallback;
}

DateTime _utcMidnight(CalendarDate day) =>
    DateTime.utc(day.year, day.month, day.day);

CalendarDate _dayOf(DateTime utcMidnight) =>
    CalendarDate(utcMidnight.year, utcMidnight.month, utcMidnight.day);

DedupeFields _fieldsOfParsed(ParsedTransaction p, {required bool dayOnly}) =>
    DedupeFields(
      dayOnly: dayOnly,
      amountMinor: p.amountMinor,
      direction: transactionDirectionFor(p.direction),
      occurredAt: p.time,
      receipt: p.receipt,
      counterparty: p.counterparty,
      dedupeKey: p.dedupeKey,
      kind: transactionKindOf(p),
    );

/// [number] as digits, with a Kenyan phone number's country code as a
/// leading 0, so `+254 700 000 000` and `0700 000 000` are one number.
String? _phoneDigits(String? number) {
  if (number == null) return null;
  final digits = number.replaceAll(RegExp(r'[\s+-]'), '');
  return RegExp(r'^254\d{9}$').hasMatch(digits)
      ? '0${digits.substring(3)}'
      : digits;
}

/// [r] as the balance walk reads it: in its own currency, or as
/// [inAccountMinor] of [accountCurrency], what it moved its account by when
/// it moved in another currency.
LedgerEntry _walkEntryOf(
  TransactionRecord r, [
  int? inAccountMinor,
  String? accountCurrency,
]) => LedgerEntry(
  id: r.id,
  accountId: r.accountId,
  occurredAt: r.occurredAt,
  amountMinor: inAccountMinor ?? r.amountMinor,
  direction: r.direction,
  kind: r.kind ?? TransactionKind.bank,
  currency: inAccountMinor != null ? accountCurrency! : r.currency,
  feeMinor: r.feeMinor,
  transferPairId: r.transferPairId,
  transferAccountId: r.transferAccountId,
  source: r.source,
  balanceAfterMinor: r.balanceAfterMinor,
  claimedBalanceMinor: r.claimedBalanceMinor,
  owedAfterMinor: r.owedAfterMinor,
  owedDueAt: r.owedDueAt,
);

DedupeFields _fieldsOfRecord(TransactionRecord t, int? inLineCurrency) =>
    DedupeFields(
      amountMinor: t.amountMinor,
      direction: t.direction,
      occurredAt: t.occurredAt,
      receipt: t.receiptNo,
      counterparty: t.counterpartyName,
      dedupeKey: t.dedupeKey,
      kind: t.kind,
      inLineCurrencyMinor: inLineCurrency,
    );

/// What each of [records] in another currency than [currency], a
/// statement's, moved in it, by id ([recordIn]): those without a rate, or
/// without [converter], are left out.
Map<int, int> _inCurrencyOf(
  Iterable<TransactionRecord> records,
  String currency,
  CurrencyConverter? converter,
) => {
  if (converter != null)
    for (final t in records)
      if (t.currency != currency) t.id: ?recordIn(t, currency, converter),
};

final statementImporterProvider = Provider<StatementImporter>(
  (ref) => StatementImporter(
    // Unreachable in a build without a PDF engine: import is hidden there.
    extractor:
        ref.watch(pdfTextExtractorProvider) ??
        (throw StateError('This build has no PDF engine')),
    read: ref.watch(statementReadBatchProvider),
    accounts: ref.watch(accountsRepositoryProvider),
    transactions: ref.watch(transactionsRepositoryProvider),
    imports: ref.watch(statementImportsRepositoryProvider),
    institutions: ref.watch(institutionCatalogueProvider),
    now: ref.watch(clockProvider),
    linePhones: () => readLinePhones(ref.read(appDatabaseProvider)),
    converter: ref.watch(currencyConverterProvider),
  ),
);

/// How statements are read. Tests swap in [readStatement], since a
/// background isolate does not run inside widget tests.
final statementReadBatchProvider = Provider<StatementReadBatch>(
  (ref) => readStatementInBackground,
);
