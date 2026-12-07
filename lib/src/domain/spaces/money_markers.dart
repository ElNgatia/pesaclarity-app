import 'space.dart';

/// A Buy Goods till number: 5 to 7 digits.
bool isTillNumber(String value) => RegExp(r'^\d{5,7}$').hasMatch(value);

/// A paybill (business) number: 5 to 7 digits, like a till.
bool isPaybillNumber(String value) => isTillNumber(value);

/// A till as shown on screen: the first three digits and the last, such
/// as `512 *** 4`.
String maskTill(String till) => till.length < 5
    ? till
    : '${till.substring(0, 3)} *** ${till.substring(till.length - 1)}';

/// The space whose till, paybill or Pochi a payment came in through, or
/// null when none claims it and it stays where it is (Personal).
///
/// [till] is the Buy Goods till a payment names, [paybill] the paybill it
/// names, and [toPochi] says it was
/// paid to the line's Pochi la Biashara. Parsed transactions carry neither
/// yet: the message rules wait on samples (issue #149).
String? spaceForMarker(
  List<Space> spaces, {
  String? till,
  String? paybill,
  bool toPochi = false,
}) {
  for (final space in spaces) {
    if (space.kind != SpaceKind.business) continue;
    if (till != null && space.tills.contains(till)) return space.id;
    if (paybill != null && space.paybills.contains(paybill)) return space.id;
  }
  if (!toPochi) return null;
  for (final space in spaces) {
    if (space.kind == SpaceKind.business && space.pochi) return space.id;
  }
  return null;
}
