import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/reader/message_reading.dart';
import '../../../domain/review/review_item_info.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../../accounts/application/institution_catalogue.dart';
import '../../balances/presentation/balance_warning.dart';
import '../application/review_draft.dart';
import '../application/review_providers.dart';
import '../application/skip_providers.dart';
import 'skip_widgets.dart';
import 'sort_from_widgets.dart';

/// Messages from the person's accounts that no parser rule read, each with
/// what the reader suggests, then those set aside in the same words as one
/// the person said is not money. Opened from the Home card.
class ReviewInboxScreen extends ConsumerStatefulWidget {
  const ReviewInboxScreen({super.key});

  @override
  ConsumerState<ReviewInboxScreen> createState() => _ReviewInboxState();
}

class _ReviewInboxState extends ConsumerState<ReviewInboxScreen> {
  /// The account and kind of message skipped last, to offer the rest.
  String? _like;

  /// Messages skipped here, gone at once while the list reads again.
  final _gone = <int>{};

  static String _likeOf(ReviewItemInfo item) =>
      '${item.institutionId}|${item.reason}';

  Future<void> _skip(ReviewItemInfo item, String name) async {
    setState(() {
      _like = _likeOf(item);
      _gone.add(item.id);
    });
    await skipWithNote(
      context,
      ref,
      onUndo: () => setState(() => _gone.remove(item.id)),
      [
        (
          key: skippedMessageKey(item.id),
          title: 'A message from $name',
          detail: shortDate(CalendarDate.local(item.receivedAt)),
        ),
      ],
      said: 'Skipped a message from $name.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final pending = ref.watch(pendingReviewProvider);
    final items = [
      for (final i in pending.value ?? const <ReviewItemInfo>[])
        if (!_gone.contains(i.id)) i,
    ];
    final setAside = ref.watch(setAsideReviewProvider).value ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages to check'),
        actions: const [AmountsEye(), SizedBox(width: 8)],
      ),
      body: switch (pending) {
        AsyncValue(hasValue: false, hasError: true) => ErrorView(
          'Messages to check could not load.',
          onRetry: () => ref.invalidate(pendingReviewProvider),
        ),
        AsyncValue(hasValue: false) => const LoadingView(),
        _ => ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            Text(
              'New wording from your accounts. Check each one once and Pesa '
              'Clarity reads it next time.',
              style: theme.textTheme.bodyLarge!.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 12),
            const StartFromCard(),
            const BalanceWarningCards(),
            if (_like case final like?)
              if ([
                    for (final i in items)
                      if (_likeOf(i) == like) i,
                  ]
                  case final rest when rest.length > 1)
                Card(
                  key: const Key('skip-all-like'),
                  child: ListTile(
                    title: const Text('Skip all like this?'),
                    subtitle: Text(
                      '${rest.length} more from the same account, in the same '
                      'words. They wait in Profile › Sorting › Skipped.',
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        setState(() {
                          _like = null;
                          _gone.addAll([for (final i in rest) i.id]);
                        });
                        await skipWithNote(context, ref, [
                          for (final i in rest)
                            (
                              key: skippedMessageKey(i.id),
                              title: 'A message from ${i.sender}',
                              detail: shortDate(
                                CalendarDate.local(i.receivedAt),
                              ),
                            ),
                        ], said: 'Skipped ${rest.length} messages.');
                      },
                      child: Text('Skip ${rest.length}'),
                    ),
                  ),
                ),
            if (items.isEmpty)
              const EmptyNote(
                'All checked. Messages with new wording show here.',
              )
            else
              GroupedSection(
                footer:
                    'The message text stays encrypted on this phone and is '
                    'deleted once you check it.',
                children: [
                  for (final item in items)
                    _ItemTile(item, onSkip: (name) => _skip(item, name)),
                ],
              ),
            if (setAside.isNotEmpty)
              GroupedSection(
                key: const Key('review-set-aside'),
                header: 'Set aside as not money',
                footer:
                    'In the same words as a message you said is not money. '
                    'If one is money, open it and add it: the rest like it '
                    'come back to check.',
                children: [
                  for (final item in setAside) _ItemTile(item, onSkip: null),
                ],
              ),
          ],
        ),
      },
    );
  }
}

String _initials(String name) {
  final words = name.split(' ').where((w) => w.isNotEmpty).toList();
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}

/// "Money out · 1,250 to Example Grocers", or null when nothing was read.
String? suggestionLabel(ReviewDraft draft, {bool hidden = false}) {
  if (draft.kind == MessageKind.notTransaction) return 'A notice';
  final amount = draft.amountMinor;
  if (amount == null) return null;
  final out = draft.kind == MessageKind.moneyOut;
  final money = moneyOrHidden(hidden: hidden, amount, withCurrency: false);
  final party = draft.counterparty;
  return '${out ? 'Money out' : 'Money in'} · $money'
      '${party == null ? '' : '${out ? ' to' : ' from'} $party'}';
}

class _ItemTile extends ConsumerWidget {
  const _ItemTile(this.item, {required this.onSkip});

  final ReviewItemInfo item;

  /// Skips the message, by the name of its account; null where a row is
  /// not skipped (one already set aside).
  final void Function(String name)? onSkip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final institution = ref
        .watch(institutionCatalogueProvider)
        .where((i) => i.id == item.institutionId)
        .firstOrNull;
    final name = institution?.name ?? item.sender;
    final reading = ref.watch(reviewReadingProvider(item.id));
    final suggestion = reading == null
        ? null
        : suggestionLabel(
            ReviewDraft.fromReading(reading),
            hidden: AmountsHidden.of(context),
          );
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final day = CalendarDate.local(item.receivedAt);
    final when = day == today
        ? 'Today ${formatTime(item.receivedAt)}'
        : dayHeading(day, today: today);
    final body = item.body ?? '';

    final title = Row(
      children: [
        Expanded(child: Text(name)),
        Text(when, style: theme.textTheme.bodySmall),
      ],
    );
    final subtitle = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(body, maxLines: 2, overflow: TextOverflow.ellipsis),
        if (suggestion != null)
          Text(
            'Suggested: $suggestion',
            style: TextStyle(
              color: colors.successText,
              fontWeight: FontWeight.w500,
            ),
          ),
      ],
    );
    void open() => context.push(AppRoutes.reviewMessage(item.id));
    final skip = onSkip;
    if (skip != null) {
      return SkipRow(
        rowKey: ValueKey('review-item-${item.id}'),
        leading: InitialsBadge(_initials(name)),
        title: title,
        subtitle: subtitle,
        onTap: open,
        onSkip: () => skip(name),
      );
    }
    return ListTile(
      key: Key('review-item-${item.id}'),
      leading: InitialsBadge(_initials(name)),
      title: title,
      subtitle: subtitle,
      isThreeLine: true,
      onTap: open,
    );
  }
}
