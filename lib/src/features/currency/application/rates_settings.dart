import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/rates_client.dart';

/// Whether this build can fetch rates.
final ratesConfiguredProvider = Provider<bool>(
  (ref) => ratesUrl(ratesUrlDefine, 'USD') != null,
);

/// The credit this build shows under the rates, or null when none is set.
final ratesSourceProvider = Provider<RatesSource?>(
  (ref) => ratesSource(ratesSourceNameDefine, ratesSourceUrlDefine),
);

/// Opens a link in the browser; tests swap in a fake.
final linkOpenerProvider = Provider<Future<bool> Function(Uri)>(
  (ref) =>
      (uri) => launchUrl(uri, mode: LaunchMode.externalApplication),
);
