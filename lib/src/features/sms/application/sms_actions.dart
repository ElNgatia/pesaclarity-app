import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/sms_source.dart';

/// The Shortcuts automation that passes messages to the app on iPhone.
final shortcutConnectionProvider = Provider<ShortcutConnection>(
  (ref) => const ShortcutSmsSource(),
);

/// When the automation last passed a message, or null before the first.
final lastShortcutMessageProvider = FutureProvider.autoDispose<DateTime?>(
  (ref) => ref.watch(shortcutConnectionProvider).lastArrival(),
);

/// Whether messages come one at a time through the iPhone Shortcut, so
/// there is no inbox to read again.
final messagesComeThroughShortcutProvider = Provider<bool>(
  (ref) => ref.watch(smsSourceProvider) is ShortcutSmsSource,
);

/// Opens the phone's settings, to let the app read messages.
Future<void> openMessageSettings(WidgetRef ref) =>
    ref.read(smsSourceProvider).openSettings();
