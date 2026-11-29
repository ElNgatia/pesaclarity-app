import '../enums.dart';
import '../ledger/message_twins.dart';

/// The fields used to tell whether two records are the same transaction.
class DedupeFields {
  const DedupeFields({
    required this.amountMinor,
    required this.direction,
    required this.occurredAt,
    this.receipt,
    this.counterparty,
    this.dedupeKey,
    this.dayOnly = false,
    this.kind,
    this.inLineCurrencyMinor,
  });

  final int amountMinor;
  final TransactionDirection direction;
  final DateTime occurredAt;

  /// For a ledger transaction in another currency than the statement's
  /// lines, such as a card payment abroad its message gave in dollars:
  /// about what it took from the account in the lines' currency, at the
  /// rate the person got or the rates of its day. Null otherwise.
  final int? inLineCurrencyMinor;

  /// The institution's reference, such as an M-Pesa receipt number.
  final String? receipt;

  /// The other party's name as printed.
  final String? counterparty;

  /// ujumbe's receipt, amount and minute key.
  final String? dedupeKey;

  /// Whether [occurredAt] is only a date, as on a statement that prints no
  /// times (KCB's): the transaction happened some time that day.
  final bool dayOnly;

  /// What kind of transaction it is, when known.
  final TransactionKind? kind;
}

/// A transaction already in the ledger.
class LedgerCandidate {
  const LedgerCandidate(this.id, this.fields);

  final int id;
  final DedupeFields fields;
}

/// How close in time two records without a shared receipt must be to count
/// as the same transaction. SMS times are to the minute and can come from
/// when the phone received the message.
const defaultDedupeWindow = Duration(minutes: 10);

/// For each of [lines] from a statement, the id of the [existing] ledger
/// transaction it duplicates, or null when it is new.
///
/// A line matches, in order of preference: the same dedupe key, the same
/// way and of the same kind (a payment Fuliza paid for in full and the
/// Fuliza line for it print one code, amount and minute); the same
/// receipt, amount and direction; when the receipts do not contradict
/// each other, the same amount, direction and counterparty within [window];
/// or, for a line with only a date ([DedupeFields.dayOnly]), the same
/// amount and direction on that day, at [dayOffset] from UTC, with no
/// receipt of the same shape that differs. A bank's SMS often names
/// neither the statement's reference nor its counterparty ("Pesalink
/// Outgoing"), or prints a reference of another kind. Each existing
/// transaction matches at most one line.
///
/// A transaction in another currency than the lines
/// ([DedupeFields.inLineCurrencyMinor]), such as a card payment abroad,
/// never matches by its amount: last, it matches a line the same way
/// within [window] (the same day for a line with only a date), with no
/// receipt that rules it out as above, whose amount it agrees with as a
/// card payment and its account's debit do ([cardAmountsAgree]), the
/// closest first. A transaction two such lines of different amounts fit,
/// or a line two such transactions of different amounts fit, matches
/// none: it could be either, such as the bank's debit for a card payment
/// and a purchase in the account's currency that day.
List<int?> matchStatementLines(
  List<DedupeFields> lines,
  List<LedgerCandidate> existing, {
  Duration window = defaultDedupeWindow,
  Duration dayOffset = Duration.zero,
}) {
  final used = <int>{};
  final result = List<int?>.filled(lines.length, null);

  void pass(bool Function(DedupeFields line, DedupeFields known) matches) {
    for (var i = 0; i < lines.length; i++) {
      if (result[i] != null) continue;
      LedgerCandidate? best;
      for (final candidate in existing) {
        if (used.contains(candidate.id)) continue;
        if (!matches(lines[i], candidate.fields)) continue;
        if (best == null ||
            _distance(lines[i], candidate.fields) <
                _distance(lines[i], best.fields)) {
          best = candidate;
        }
      }
      if (best != null) {
        used.add(best.id);
        result[i] = best.id;
      }
    }
  }

  bool sameAmount(DedupeFields a, DedupeFields b) =>
      b.inLineCurrencyMinor == null && a.amountMinor == b.amountMinor;

  pass(
    (a, b) =>
        a.dedupeKey != null &&
        a.dedupeKey == b.dedupeKey &&
        a.direction == b.direction &&
        _kindsAgree(a.kind, b.kind),
  );
  pass(
    (a, b) =>
        _sameReceipt(a, b) && sameAmount(a, b) && a.direction == b.direction,
  );
  pass(
    (a, b) =>
        !_receiptsDiffer(a, b) &&
        sameAmount(a, b) &&
        a.direction == b.direction &&
        _distance(a, b) <= window &&
        _sameParty(a.counterparty, b.counterparty),
  );
  pass(
    (a, b) =>
        a.dayOnly &&
        !_sameShapeReceiptsDiffer(a, b) &&
        sameAmount(a, b) &&
        a.direction == b.direction &&
        _dayOf(a.occurredAt, dayOffset) == _dayOf(b.occurredAt, dayOffset),
  );
  // Payments in another currency, the closest amounts paired first.
  final abroad = <(int, LedgerCandidate, int)>[];
  for (var i = 0; i < lines.length; i++) {
    if (result[i] != null) continue;
    final a = lines[i];
    for (final candidate in existing) {
      final b = candidate.fields;
      final inLines = b.inLineCurrencyMinor;
      if (inLines == null ||
          used.contains(candidate.id) ||
          a.direction != b.direction ||
          !(a.dayOnly
              ? !_sameShapeReceiptsDiffer(a, b) &&
                    _dayOf(a.occurredAt, dayOffset) ==
                        _dayOf(b.occurredAt, dayOffset)
              : !_receiptsDiffer(a, b) && _distance(a, b) <= window) ||
          !cardAmountsAgree(
            foreignInBase: inLines,
            accountInBase: a.amountMinor,
          )) {
        continue;
      }
      abroad.add((i, candidate, (a.amountMinor - inLines).abs()));
    }
  }
  final amountsFor = <int, Set<int>>{};
  final amountsOn = <int, Set<int>>{};
  for (final (i, candidate, _) in abroad) {
    (amountsFor[candidate.id] ??= {}).add(lines[i].amountMinor);
    (amountsOn[i] ??= {}).add(candidate.fields.inLineCurrencyMinor!);
  }
  abroad
    ..removeWhere(
      (x) => amountsFor[x.$2.id]!.length > 1 || amountsOn[x.$1]!.length > 1,
    )
    ..sort(
      (x, y) => x.$3 != y.$3
          ? x.$3.compareTo(y.$3)
          : x.$1 != y.$1
          ? x.$1.compareTo(y.$1)
          : x.$2.id.compareTo(y.$2.id),
    );
  for (final (i, candidate, _) in abroad) {
    if (result[i] != null || used.contains(candidate.id)) continue;
    used.add(candidate.id);
    result[i] = candidate.id;
  }
  return result;
}

/// Whether kinds [a] and [b] can be one transaction's: either unknown or a
/// plain bank alert, or the same.
bool _kindsAgree(TransactionKind? a, TransactionKind? b) =>
    a == null ||
    b == null ||
    a == b ||
    a == TransactionKind.bank ||
    b == TransactionKind.bank;

DateTime _dayOf(DateTime time, Duration offset) {
  final t = time.toUtc().add(offset);
  return DateTime.utc(t.year, t.month, t.day);
}

/// Two receipts of one kind (the same length, such as two FT references)
/// that differ: two transactions. Receipts of different kinds, such as a
/// statement's FT reference and an SMS's long transfer code, can be the
/// same money.
bool _sameShapeReceiptsDiffer(DedupeFields a, DedupeFields b) {
  final ra = _normalReceipt(a.receipt), rb = _normalReceipt(b.receipt);
  return ra != null && rb != null && ra.length == rb.length && ra != rb;
}

Duration _distance(DedupeFields a, DedupeFields b) =>
    a.occurredAt.difference(b.occurredAt).abs();

String? _normalReceipt(String? receipt) {
  final r = receipt?.trim().toUpperCase();
  return r == null || r.isEmpty ? null : r;
}

bool _sameReceipt(DedupeFields a, DedupeFields b) {
  final r = _normalReceipt(a.receipt);
  return r != null && r == _normalReceipt(b.receipt);
}

bool _receiptsDiffer(DedupeFields a, DedupeFields b) {
  final ra = _normalReceipt(a.receipt), rb = _normalReceipt(b.receipt);
  return ra != null && rb != null && ra != rb;
}

bool _sameParty(String? a, String? b) {
  String? normal(String? s) {
    final n = s?.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    return n == null || n.isEmpty ? null : n;
  }

  final na = normal(a), nb = normal(b);
  return na != null && na == nb;
}
