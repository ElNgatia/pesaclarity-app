import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../../payees/presentation/transaction_sheet.dart';
import '../application/skip_providers.dart';
import 'sort_from_widgets.dart';

/// Profile › Sorting: what was skipped, to sort later.
class SortingScreen extends ConsumerWidget {
  const SortingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skipped = ref.watch(skippedItemsProvider).value ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('Sorting')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          const SortFromSettings(),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: LabelValueRow(
                key: const Key('sorting-skipped'),
                label: 'Skipped',
                detail: 'In your totals and Activity, not asked about',
                value: '${skipped.length}',
                onTap: () => context.push(AppRoutes.skipped),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Everything skipped, newest first. Tapping one brings it back and opens
/// it to sort.
class SkippedScreen extends ConsumerWidget {
  const SkippedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skipped = ref.watch(skippedItemsProvider).value ?? const [];
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final todays = [
      for (final s in skipped)
        if (CalendarDate.local(s.skippedAt) == today) s,
    ];
    final earlier = [
      for (final s in skipped)
        if (CalendarDate.local(s.skippedAt) != today) s,
    ];

    Future<void> open(SkippedItem s) async {
      await unskipItems(ref, [s.key]);
      if (!context.mounted) return;
      final (kind, id) = switch (s.key.split(':')) {
        [final k, final v] => (k, int.tryParse(v)),
        _ => ('', null),
      };
      if (kind == 'transaction' && id != null) {
        await showTransactionSheet(context, id);
      } else if (kind == 'message' && id != null) {
        await context.push(AppRoutes.reviewMessage(id));
      } else {
        showNote(context, '${s.title} is back in Things to sort.');
      }
    }

    Widget row(SkippedItem s) => ListTile(
      key: Key('skipped-${s.key}'),
      title: Text(s.title),
      subtitle: Text(
        [
          shortDate(CalendarDate.local(s.skippedAt)),
          s.detail,
        ].where((p) => p.isNotEmpty).join(' · '),
      ),
      trailing: Icon(Icons.chevron_right, color: colors.textMuted),
      onTap: () => open(s),
    );

    return Scaffold(
      appBar: AppBar(title: Text('Skipped (${skipped.length})')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          Text(
            'In your totals and in Activity. Tap one to sort it; it leaves '
            'this list.',
            style: theme.textTheme.bodyLarge!.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: 12),
          if (skipped.isEmpty) const EmptyNote('Nothing skipped.'),
          if (todays.isNotEmpty)
            GroupedSection(
              header: 'Skipped today',
              children: [for (final s in todays) row(s)],
            ),
          if (earlier.isNotEmpty)
            GroupedSection(
              header: 'Earlier',
              children: [for (final s in earlier) row(s)],
            ),
        ],
      ),
    );
  }
}
