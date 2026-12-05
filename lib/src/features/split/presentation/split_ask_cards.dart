import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../payees/application/payee_providers.dart';
import '../application/split_providers.dart';
import 'split_screen.dart';

/// What a split that looked off asks.
abstract final class SplitAskText {
  static String title(String payee) => 'Split this $payee payment?';
  static const body =
      "It didn't look like the usual split, so it was left whole.";
  static const split = 'Split it';
  static const leave = 'Leave whole';
}

/// Things to sort's cards for payments whose remembered split looked off:
/// "Split it" opens the split screen, "Leave whole" stops asking.
class SplitAskCards extends ConsumerWidget {
  const SplitAskCards({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asks = ref.watch(splitAsksProvider).value ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final ask in asks) _AskCard(ask.transactionId)],
    );
  }
}

class _AskCard extends ConsumerWidget {
  const _AskCard(this.id);

  final int id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final detail = ref.watch(transactionDetailProvider(id)).value;
    final name = detail?.payee?.displayName ?? detail?.record.counterpartyName;
    return Card(
      key: Key('split-ask-$id'),
      child: Padding(
        padding: const EdgeInsets.all(Layout.cardPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              SplitAskText.title(name ?? 'this'),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              SplitAskText.body,
              style: theme.textTheme.bodyMedium!.copyWith(
                color: PesaColors.of(context).textMuted,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () async {
                    await ref.read(splitActionsProvider).dismissAsk(id);
                    if (context.mounted) await openSplit(context, id);
                  },
                  child: const Text(SplitAskText.split),
                ),
                TextButton(
                  onPressed: () =>
                      ref.read(splitActionsProvider).dismissAsk(id),
                  child: const Text(SplitAskText.leave),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
