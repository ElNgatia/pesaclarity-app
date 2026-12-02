import '../ledger/activity_feed.dart';
import '../time/calendar.dart';
import 'reminder_schedule.dart';

/// What a tapped reminder points at: its [kind], and for some kinds an
/// [id], such as which bill.
class ReminderTap {
  const ReminderTap(this.kind, [this.id]);

  final ReminderKind kind;
  final String? id;

  /// For a bill: its due date and name, from an id `yyyy-mm-dd/name`.
  ({CalendarDate due, String name})? get bill {
    final id = this.id;
    if (kind != ReminderKind.bill || id == null) return null;
    final slash = id.indexOf('/');
    if (slash < 0) return null;
    final due = parseCalendarDate(id.substring(0, slash));
    final name = id.substring(slash + 1);
    if (due == null || name.isEmpty) return null;
    return (due: due, name: name);
  }

  @override
  bool operator ==(Object other) =>
      other is ReminderTap && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  @override
  String toString() => reminderPayload(kind, id);
}

/// A notification's payload: `kind`, or `kind:id`, such as
/// `bill:2026-12-05/Rent`.
String reminderPayload(ReminderKind kind, [String? id]) =>
    id == null || id.isEmpty ? kind.name : '${kind.name}:$id';

/// The id of a bill's reminder, read back by [ReminderTap.bill].
String billReminderId(CalendarDate due, String name) => '$due/$name';

/// Reads a payload made by [reminderPayload]; null when it is missing or
/// names no kind this app knows.
ReminderTap? parseReminderPayload(String? payload) {
  if (payload == null || payload.isEmpty) return null;
  final colon = payload.indexOf(':');
  final name = colon < 0 ? payload : payload.substring(0, colon);
  final id = colon < 0 ? null : payload.substring(colon + 1);
  for (final kind in ReminderKind.values) {
    if (kind.name == name) {
      return ReminderTap(kind, id == null || id.isEmpty ? null : id);
    }
  }
  return null;
}
