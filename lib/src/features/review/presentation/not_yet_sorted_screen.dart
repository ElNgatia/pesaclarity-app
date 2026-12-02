import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../../activity/application/transaction_edit.dart';
import '../../payees/presentation/transaction_sheet.dart';
import '../application/skip_providers.dart';
import 'skip_widgets.dart';
import 'sort_from_widgets.dart';

/// Not yet sorted: spending with no category and money in with no name,
/// each with Skip and a swipe. A likely duplicate is never skipped: it
/// asks to keep both or remove one.
class NotYetSortedScreen extends ConsumerStatefulWidget {
  const NotYetSortedScreen({super.key});

  @override
  ConsumerState<NotYetSortedScreen> createState() => _NotYetSortedState();
}

class _NotYetSortedState extends ConsumerState<NotYetSortedScreen> {
  UnsortedKind? _only;

  /// The name of the row skipped last, to offer skipping the rest like it.
  String? _likeKey;

  /// Rows skipped here, gone at once while the list reads again: a row
  /// swiped away must leave the tree straight away.
  final _gone = <int>{};

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(unsortedItemsProvider);
    final all = [
      for (final i in async.value ?? const <UnsortedItem>[])
        if (!_gone.contains(i.entry.id)) i,
    ];
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final dupes = [
      for (final i in all)
        if (i.duplicateOf != null && i.entry.id < i.duplicateOf!) i,
    ];
    final listed = [
      for (final i in all)
        if (i.duplicateOf == null) i,
    ];
    final rows = [
      for (final i in listed)
        if (_only == null || i.kind == _only) i,
    ];
    final like = _likeKey == null
        ? const <UnsortedItem>[]
        : [
            for (final i in all)
              if (i.duplicateOf == null && i.likeKey == _likeKey) i,
          ];
    int count(UnsortedKind k) => listed.where((i) => i.kind == k).length;

    String detail(UnsortedItem i) => [
      shownMoney(context, i.entry.amountMinor, withCurrency: true) +
          (i.entry.isInflow ? ' in' : ''),
      dayHeading(i.entry.date, today: today),
      if (i.kind == UnsortedKind.noCategory) 'no category' else 'no name',
    ].join(' · ');

    ToSkip toSkip(UnsortedItem i) => (
      key: skippedTransactionKey(i.entry.id),
      title: i.name,
      detail: detail(i),
    );

    Future<void> skip(UnsortedItem i) async {
      setState(() {
        _likeKey = i.likeKey;
        _gone.add(i.entry.id);
      });
      await skipWithNote(context, ref, [toSkip(i)], said: 'Skipped ${i.name}.');
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Not yet sorted'),
        actions: const [AmountsEye(), SizedBox(width: 8)],
      ),
      body: async.hasValue
          ? ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              children: [
                Text(
                  'Spending with no category and money in with no name.',
                  style: theme.textTheme.bodyLarge!.copyWith(
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                const StartFromCard(),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (kind, label) in [
                      (null, 'All ${listed.length}'),
                      (
                        UnsortedKind.noCategory,
                        'No category ${count(UnsortedKind.noCategory)}',
                      ),
                      (
                        UnsortedKind.noName,
                        'No name ${count(UnsortedKind.noName)}',
                      ),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: _only == kind,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _only = kind),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (like.length > 1)
                  Card(
                    key: const Key('skip-all-like'),
                    child: ListTile(
                      title: Text(
                        'Skip all ${like.length} from ${like.first.name}?',
                      ),
                      subtitle: const Text(
                        'They stay in totals and in Activity.',
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          final name = like.first.name;
                          setState(() {
                            _likeKey = null;
                            _gone.addAll([for (final i in like) i.entry.id]);
                          });
                          await skipWithNote(context, ref, [
                            for (final i in like) toSkip(i),
                          ], said: 'Skipped ${like.length} from $name.');
                        },
                        child: Text('Skip ${like.length}'),
                      ),
                    ),
                  ),
                if (dupes.isNotEmpty)
                  GroupedSection(
                    header: 'Ask first',
                    children: [for (final d in dupes) _DuplicateTile(d)],
                  ),
                if (rows.isEmpty)
                  const EmptyNote('Nothing left to sort here.')
                else
                  GroupedSection(
                    footer:
                        'Swipe a row left to skip it. Tap a row to sort it. '
                        'Skipped rows stay in your totals.',
                    children: [
                      for (final i in rows)
                        SkipRow(
                          rowKey: ValueKey('unsorted-${i.entry.id}'),
                          title: Text(i.name),
                          subtitle: Text(detail(i)),
                          onTap: () =>
                              showTransactionSheet(context, i.entry.id),
                          onSkip: () => skip(i),
                        ),
                    ],
                  ),
              ],
            )
          : async.hasError
          ? ErrorView(
              'Not yet sorted could not load.',
              onRetry: () => ref.invalidate(unsortedItemsProvider),
            )
          : const LoadingView(),
    );
  }
}

/// Two rows that look like one payment: never skipped. "Keep both" says
/// they are both real; "Remove one" deletes the later, to Recently
/// deleted.
class _DuplicateTile extends ConsumerWidget {
  const _DuplicateTile(this.item);

  final UnsortedItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = Theme.of(context).colorScheme.error;
    final e = item.entry;
    final other = item.duplicateOf!;
    final amount = shownMoney(context, e.amountMinor, withCurrency: true);
    return Column(
      key: Key('duplicate-${e.id}'),
      children: [
        ListTile(
          title: Text('Looks like a duplicate', style: TextStyle(color: error)),
          subtitle: Text(
            '$amount ${e.isInflow ? 'from' : 'to'} ${item.name} twice on '
            '${shortDate(e.date)}. Skipping would keep both in your totals.',
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                key: Key('keep-both-${e.id}'),
                onPressed: () =>
                    ref.read(keptBothProvider.notifier).keepBoth(e.id, other),
                child: const Text('Keep both'),
              ),
              TextButton(
                key: Key('remove-one-${e.id}'),
                onPressed: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final undo = await ref
                      .read(transactionEditorProvider)
                      .delete(other);
                  showNoteOn(
                    messenger,
                    'Removed one. It is in Recently deleted.',
                    action: undo == null ? null : 'Undo',
                    onAction: undo,
                  );
                },
                child: const Text('Remove one'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
