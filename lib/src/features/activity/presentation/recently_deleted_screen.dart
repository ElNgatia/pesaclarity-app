import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../spaces/application/spaces_providers.dart';
import '../application/activity_providers.dart';
import '../application/transaction_edit.dart';

/// What Recently deleted transactions says (decision 0036).
abstract final class DeletedText {
  static const title = 'Recently deleted transactions';
  static const kept = 'Kept for 30 days, then gone';

  static String intro(String space) =>
      'Transactions you typed in and deleted in $space, kept on this '
      'phone. Each goes for good on its date.';

  static const none =
      'Transactions you type in and then delete show here for 30 days.';
  static const restore = 'Restore';
  static const addedByHand = 'Added by hand';
  static String back(String name) => 'Put back $name.';
  static const notBack = 'It could not come back: its account is gone.';
  static const couldNotLoad = 'Recently deleted could not load.';
  static const deleteNow = 'Delete these now';
  static const deleteNowNote = 'They go for good today';
  static const deleteNowTitle = 'Delete these for good?';
  static const deleteNowBody = 'They cannot be brought back afterwards.';
}

/// Profile › Spaces › Recently deleted transactions: what the person
/// deleted in the open space, kept 30 days, each to put back as it was.
class RecentlyDeletedTransactionsScreen extends ConsumerWidget {
  const RecentlyDeletedTransactionsScreen({super.key});

  Future<void> _restore(
    BuildContext context,
    WidgetRef ref,
    DeletedRow row,
  ) async {
    final back = await ref
        .read(transactionEditorProvider)
        .restoreDeleted(row.id);
    if (!context.mounted) return;
    showNote(
      context,
      back
          ? DeletedText.back(row.name ?? DeletedText.addedByHand)
          : DeletedText.notBack,
      problem: !back,
    );
  }

  Future<void> _deleteNow(
    BuildContext context,
    WidgetRef ref,
    List<DeletedRow> rows,
  ) async {
    final yes = await confirmDelete(
      context,
      title: DeletedText.deleteNowTitle,
      body: DeletedText.deleteNowBody,
    );
    if (!yes) return;
    await ref.read(transactionEditorProvider).forget([
      for (final r in rows) r.id,
    ]);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(recentlyDeletedProvider);
    final accounts = ref.watch(activityAccountsProvider).value ?? const {};
    final space = ref.watch(activeSpaceProvider);
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final muted = Theme.of(context).textTheme.bodyLarge!
        .copyWith(color: PesaColors.of(context).textMuted);
    String day(DateTime at) => dayHeading(CalendarDate.local(at), today: today);
    return Scaffold(
      appBar: AppBar(title: const Text(DeletedText.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Layout.gutter,
          8,
          Layout.gutter,
          Layout.screenBottom,
        ),
        children: [
          Text(DeletedText.intro(space.name), style: muted),
          const SizedBox(height: 16),
          switch (kept) {
            AsyncData(value: final rows) when rows.isEmpty => const EmptyNote(
              DeletedText.none,
            ),
            AsyncData(value: final rows) => GroupedSection(
              children: [
                for (final r in rows)
                  ListTile(
                    key: Key('deleted-${r.id}'),
                    title: Text(r.name ?? DeletedText.addedByHand),
                    subtitle: Text(
                      [
                        shownMoney(
                          context,
                          r.outflow ? -r.amountMinor : r.amountMinor,
                          currency: r.currency,
                        ),
                        ?accounts[r.accountId]?.name,
                        day(r.occurredAt),
                        'goes on ${day(r.goesAt)}',
                      ].join(' · '),
                    ),
                    trailing: PillButton(
                      key: Key('deleted-restore-${r.id}'),
                      label: DeletedText.restore,
                      onPressed: () => _restore(context, ref, r),
                    ),
                  ),
              ],
            ),
            AsyncError() => ErrorView(
              DeletedText.couldNotLoad,
              onRetry: () => ref.invalidate(recentlyDeletedProvider),
            ),
            _ => const LoadingView(inList: true),
          },
          if (kept.value case final rows? when rows.isNotEmpty) ...[
            const SizedBox(height: 16),
            GroupedSection(
              children: [
                ListTile(
                  key: const Key('deleted-delete-now'),
                  title: Text(
                    DeletedText.deleteNow,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  subtitle: const Text(DeletedText.deleteNowNote),
                  onTap: () => _deleteNow(context, ref, rows),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
