import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/reminders/reminder_payload.dart';
import '../data/reminder_notifications.dart';

/// The reminders the person tapped: the one that started the app, and each
/// one tapped while it runs. Payloads this app cannot read are left out.
class ReminderTaps {
  const ReminderTaps(this._notifications);

  final ReminderNotifications _notifications;

  Stream<ReminderTap> get taps => _notifications.taps
      .map(parseReminderPayload)
      .where((tap) => tap != null)
      .cast<ReminderTap>();

  Future<ReminderTap?> launch() async =>
      parseReminderPayload(await _notifications.launchPayload());
}

final reminderTapsProvider = Provider<ReminderTaps>(
  (ref) => ReminderTaps(ref.watch(reminderNotificationsProvider)),
);
