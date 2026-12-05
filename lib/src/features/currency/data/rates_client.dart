// The rates client lives in the shared data layer, where the currency
// settings that fetch rates are kept.
export '../../../data/currency/rates_client.dart';

/// Who provides the rates, as their terms ask to be credited. Set at build
/// time with `--dart-define=PESACLARITY_RATES_SOURCE_NAME=...` and
/// `--dart-define=PESACLARITY_RATES_SOURCE_URL=https://...`.
const ratesSourceNameDefine = String.fromEnvironment(
  'PESACLARITY_RATES_SOURCE_NAME',
);
const ratesSourceUrlDefine = String.fromEnvironment(
  'PESACLARITY_RATES_SOURCE_URL',
);

/// The rates provider's name and link, for the credit line.
typedef RatesSource = ({String name, Uri? link});

/// The credit from [name] and [url], or null without a name. A link that is
/// not https is left out.
RatesSource? ratesSource(String name, String url) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(url.trim());
  final link = uri != null && uri.isScheme('https') && uri.host.isNotEmpty
      ? uri
      : null;
  return (name: trimmed, link: link);
}
