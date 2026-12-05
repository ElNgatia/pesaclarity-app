import '../reader/field_values.dart';
import '../reader/message_reading.dart';
import '../time/calendar.dart';

/// The values of a message under review: the reader's suggestions, then
/// whatever the person changes. Becomes a ledger transaction once it has an
/// amount and is money in or out.
class ReviewDraft {
  const ReviewDraft({
    required this.kind,
    this.amountMinor,
    this.counterparty,
    this.date,
    this.minutes,
    this.balanceMinor,
    this.reference,
    this.feeMinor,
    this.phoneNumber,
    this.currency,
  });

  factory ReviewDraft.fromReading(MessageReading reading) {
    String? text(ReaderField f) => reading.fields[f]?.text;
    final party = text(ReaderField.counterparty);
    return ReviewDraft(
      kind: reading.kind,
      amountMinor: _maybe(text(ReaderField.amount), amountMinorFrom),
      counterparty: party == null ? null : counterpartyFrom(party),
      date: _maybe(text(ReaderField.date), dateFrom),
      minutes: _maybe(text(ReaderField.time), minutesFrom),
      balanceMinor: _maybe(text(ReaderField.balance), amountMinorFrom),
      reference: text(ReaderField.reference),
      feeMinor: _maybe(text(ReaderField.fee), amountMinorFrom),
      currency: _maybe(text(ReaderField.amount), currencyFrom),
      phoneNumber: party == null
          ? null
          : RegExp(r'[0-9]{2,4}\s*\*+\s*[0-9]+|0[17][0-9]{8}')
                .firstMatch(party)
                ?.group(0),
    );
  }

  static T? _maybe<T>(String? text, T? Function(String) parse) =>
      text == null ? null : parse(text);

  final MessageKind kind;
  final int? amountMinor;
  final String? counterparty;
  final CalendarDate? date;

  /// Minutes after midnight, in the person's timezone.
  final int? minutes;
  final int? balanceMinor;
  final String? reference;
  final int? feeMinor;

  /// A phone number printed with the payee, masked or not.
  final String? phoneNumber;

  /// The currency printed with the amount; null when it shows none.
  final String? currency;

  /// Whether it can be added to the ledger.
  bool get isComplete =>
      kind != MessageKind.notTransaction &&
      amountMinor != null &&
      amountMinor! > 0;

  /// When it happened: the date and time read, or when the message arrived.
  /// A date read without a time on the day the message arrived keeps the
  /// time it arrived, so it does not jump to midnight, before the messages
  /// that came earlier that day.
  DateTime occurredAt(DateTime receivedAt) {
    final day = date;
    if (day == null) return receivedAt.toUtc();
    final time = minutes;
    if (time == null) {
      return day == CalendarDate.of(receivedAt)
          ? receivedAt.toUtc()
          : day.startInstant;
    }
    return day.startInstant.add(Duration(minutes: time));
  }

  ReviewDraft copyWith({
    MessageKind? kind,
    int? amountMinor,
    String? counterparty,
    CalendarDate? date,
    int? minutes,
    String? reference,
  }) => ReviewDraft(
    kind: kind ?? this.kind,
    amountMinor: amountMinor ?? this.amountMinor,
    counterparty: counterparty ?? this.counterparty,
    date: date ?? this.date,
    minutes: minutes ?? this.minutes,
    balanceMinor: balanceMinor,
    reference: reference ?? this.reference,
    feeMinor: feeMinor,
    phoneNumber: phoneNumber,
    currency: currency,
  );
}
