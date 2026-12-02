import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/exchange_rates.dart';
import '../../../core/money/money.dart';
import '../../../data/database/app_database.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../../activity/application/activity_providers.dart';
import '../../currency/application/currency_controller.dart';
import '../../currency/presentation/base_currency_screen.dart' show formatRate;
import '../../currency/presentation/currency_picker.dart';
import '../application/account_actions.dart';

/// My accounts › the currency of an account added by hand: the one new
/// amounts typed into it are in.
class AccountCurrencyScreen extends ConsumerWidget {
  const AccountCurrencyScreen({required this.accountId, super.key});

  final int accountId;

  Future<void> _choose(
    BuildContext context,
    WidgetRef ref,
    Account account,
    String code,
  ) async {
    final navigator = Navigator.of(context);
    if (code == account.currency) {
      navigator.pop();
      return;
    }
    final count = await countInOwnCurrency(ref, account.id);
    if (!context.mounted) return;
    if (count > 0) {
      final base =
          ref.read(currencyControllerProvider).value?.base ?? BaseCurrency.code;
      final confirmed = await showAdaptiveDialog<bool>(
        context: context,
        builder: (context) => _ChangeCurrencyDialog(
          account: account,
          to: code,
          base: base,
          count: count,
        ),
      );
      if (confirmed != true) return;
    }
    if (!await setAccountCurrency(ref, account.id, code)) {
      if (context.mounted) {
        showNote(
          context,
          'Add a rate for $code first: refresh the rates, or set your own.',
        );
      }
      return;
    }
    navigator.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(activityAccountsProvider).value?[accountId];
    final settings = ref.watch(currencyControllerProvider).value;
    final region = ref.watch(deviceRegionProvider);
    return Scaffold(
      appBar: AppBar(title: Text('${account?.name ?? 'Account'} currency')),
      body: account == null
          ? const LoadingView()
          : CurrencyPicker(
              selected: account.currency,
              suggested: currencyOfRegion(region),
              onSelected: (code) => _choose(context, ref, account, code),
              subtitleOf: (code) {
                if (settings == null || code == settings.base) return null;
                final rate = settings.converter.rateFor(code);
                if (rate == null) return null;
                return '1 ${settings.base} = ${formatRate(rate)} $code';
              },
            ),
    );
  }
}

/// Count a hand-added account in another currency? What was added before
/// keeps its currency.
class _ChangeCurrencyDialog extends StatelessWidget {
  const _ChangeCurrencyDialog({
    required this.account,
    required this.to,
    required this.base,
    required this.count,
  });

  final Account account;
  final String to;
  final String base;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final from = account.currency;
    final before = count == 1
        ? 'The 1 you added before stays in $from.'
        : 'The $count you added before stay in $from.';
    return AlertDialog.adaptive(
      scrollable: true,
      key: const Key('account-currency-change'),
      title: Text('Count ${account.name} in $to?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'New amounts you add to ${account.name} will be in $to. $before',
          ),
          const SizedBox(height: 12),
          Text(
            'Totals keep adding each amount in your base currency, $base, at '
            'the rate of its day.',
            style: theme.textTheme.bodyMedium!.copyWith(
              color: colors.textMuted,
            ),
          ),
        ],
      ),
      actions: [
        DialogAction(
          key: const Key('account-currency-keep'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        DialogAction(
          key: const Key('account-currency-use'),
          onPressed: () => Navigator.pop(context, true),
          child: Text('Switch to $to'),
        ),
      ],
    );
  }
}
