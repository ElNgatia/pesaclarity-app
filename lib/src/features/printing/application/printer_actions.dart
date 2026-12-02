import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/counter_printer.dart';

/// The printers paired with the phone, read again when the screen opens
/// or Bluetooth access changes.
final pairedPrintersProvider = FutureProvider.autoDispose<List<PairedPrinter>?>(
  (ref) async {
    final printers = ref.watch(counterPrintersProvider);
    if (!await printers.supported()) return const [];
    if (!await printers.access()) return null;
    return printers.paired();
  },
);

/// Asks for access to the paired printers, then reads them again.
Future<void> askPrinterAccess(WidgetRef ref) async {
  await ref.read(counterPrintersProvider).access(ask: true);
  ref.invalidate(pairedPrintersProvider);
}

/// Opens the phone's Bluetooth settings, then reads the printers again.
Future<void> openBluetoothSettings(WidgetRef ref) async {
  await ref.read(counterPrintersProvider).openSettings();
  ref.invalidate(pairedPrintersProvider);
}
