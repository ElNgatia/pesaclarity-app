import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Anything in a message that may be an amount of money: a currency code
/// or symbol anywhere, before or after a number or on its own ("KES:500",
/// "500 KES", "Ksh250", "$20"), "/=" ("5,000/="), a number with a
/// thousands separator ("1,500") or of four or more digits ("50000"), or
/// one with cents ("12.50").
final _money = RegExp(
  r'(?<![a-z])(?:kes|kshs?|shs?|tzs|tshs?|ugx|ushs?|rwf|usd|eur|gbp)(?![a-z])'
  r'|[$€£]'
  r'|/='
  r'|\d,\d{3}'
  r'|\d{4}'
  r'|\d\.\d\d\b',
  caseSensitive: false,
);

/// The format of a notice, such as an offer or a service message, that
/// the person said is not money: kept as a fingerprint, never as its text.
///
/// Two messages are in the same format when they are the same word for
/// word, with the same punctuation, and differ only in their numbers, such
/// as a short reference: "Ref 100" and "Ref 101". Spaces count only as
/// spaces.
///
/// Null for a message that may show an amount of money, so a payment is
/// never taken for a notice: such a message is cleared on its own.
String? noticeFormat(String message) {
  if (_money.hasMatch(message)) return null;
  final shape = message
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\d+'), '#');
  if (shape.isEmpty) return null;
  return sha256.convert(utf8.encode(shape)).toString();
}

/// What "It's not money" did: how many others waiting in the message's
/// format it set aside with it, and how to put back exactly what it did.
class NotMoney {
  const NotMoney({required this.more, required this.undo});

  /// The others waiting to be checked in the message's format, set aside
  /// with it.
  final int more;

  /// Puts the message back to wait where it waited, with its text. A format
  /// it remembered is forgotten, so the others set aside with it, and later
  /// ones, wait to be checked again; one remembered before stays.
  final Future<void> Function() undo;
}
