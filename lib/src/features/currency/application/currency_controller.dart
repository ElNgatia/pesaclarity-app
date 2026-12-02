import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/exchange_rates.dart';
import '../../../data/currency/currency_service.dart' as svc;
import '../../../data/repositories/transactions_repository.dart';
import 'rates_settings.dart';

/// The phone's region, such as `KE`, from its language settings.
final deviceRegionProvider = Provider<String?>(
  (ref) => PlatformDispatcher.instance.locale.countryCode,
);

/// The base currency, the person's own rates and the latest fetched rates.
/// [svc.CurrencyService] in the data layer keeps them, so shared repositories
/// can convert without reaching into this feature.
typedef CurrencyController = svc.CurrencyService;

/// The base currency, a second one and the rates, as the person set them.
typedef CurrencySettings = svc.CurrencySettings;

/// How long setup waits for the saved currency settings before it saves
/// the choice over the defaults.
const choiceWait = svc.choiceWait;

/// How long fetched rates stay fresh.
const ratesMaxAge = svc.ratesMaxAge;

/// The currency settings (see [svc.currencyServiceProvider]).
final currencyControllerProvider = svc.currencyServiceProvider;

/// The base currency (see [svc.baseCurrencyProvider]).
final baseCurrencyProvider = svc.baseCurrencyProvider;

/// Converts amounts into the base currency.
final currencyConverterProvider = svc.currencyConverterProvider;

/// Fetches rates once the settings are read, when they are stale. The app
/// shell keeps it alive.
final ratesRefreshProvider = FutureProvider<bool>((ref) async {
  await ref.watch(currencyControllerProvider.future);
  if (!ref.watch(ratesConfiguredProvider)) return false;
  return ref.read(currencyControllerProvider.notifier).refreshRates();
});

/// [record] in the base currency, or null when it is in the base already
/// or there is no rate for it.
Converted? baseValueOf(WidgetRef ref, TransactionInfo record) {
  final converter = ref.watch(currencyConverterProvider);
  return record.currency == converter.base
      ? null
      : converter.convert(
          record.amountMinor,
          record.currency,
          record.occurredAt,
          gotCurrency: record.fxRateCurrency,
          gotRate: record.rateGot,
        );
}

/// The rate the person got for payment [id], against [currency]; with no
/// [rate], the day's rate again.
Future<void> saveRateGot(
  WidgetRef ref,
  int id, {
  required String currency,
  double? rate,
}) => ref
    .read(transactionsRepositoryProvider)
    .setRateGot(id, currency: currency, rate: rate);
