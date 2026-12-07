import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../routing/app_routes.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../balances/application/bank_balance_actions.dart';
import '../../balances/presentation/balance_text.dart';
import '../../balances/presentation/banks_today.dart';

/// Onboarding, right after the first scan: "What's in these today?" for
/// the banks whose messages never carried a balance, such as Co-op or KCB.
/// M-Pesa and banks that print one are not asked. With none to ask, it
/// goes straight on to the first insight.
class BankBalancesScreen extends ConsumerWidget {
  const BankBalancesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final banks = ref.watch(banksToAskProvider);
    void next() => context.go(AppRoutes.onboardingFirstInsight);
    if (banks case AsyncData(:final value) when value.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) next();
      });
    }
    if (banks case AsyncError()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) next();
      });
    }
    return Scaffold(
      appBar: AppBar(title: const Text(BalanceText.balancesTitle)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Layout.gutter,
            8,
            Layout.gutter,
            Layout.screenBottom,
          ),
          children: [
            Text(
              BalanceText.whatsInThese,
              style: theme.textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              BalanceText.whatsInTheseIntro,
              style: theme.textTheme.bodyLarge!.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 16),
            if (banks case AsyncData(:final value) when value.isNotEmpty) ...[
              BanksToday(value, onDone: next),
              const SizedBox(height: 8),
              Text(
                BalanceText.mpesaNotHere,
                style: theme.textTheme.bodySmall!.copyWith(
                  color: colors.textMuted,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            // While the balances add up nothing moves: with no bank to ask
            // the screen goes on by itself.
          ],
        ),
      ),
    );
  }
}
