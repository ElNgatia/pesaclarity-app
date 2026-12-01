import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../application/skip_providers.dart';
import '../application/sort_from_providers.dart';

/// What waits to be sorted, by day: rows of Not yet sorted and messages to
/// check, leaving out what was skipped.
({List<CalendarDate> rows, List<CalendarDate> messages}) _waiting(
  WidgetRef ref,
) {
  final skipped = ref.watch(skippedKeysProvider);
  return (
    rows: [
      for (final i
          in ref.watch(allUnsortedItemsProvider).value ??
              const <UnsortedItem>[])
        i.entry.date,
    ],
    messages: [
      for (final m in ref.watch(waitingMessagesProvider))
        if (!skipped.contains(skippedMessageKey(m.id))) m.day,
    ],
  );
}

/// At the top of Things to sort, Not yet sorted and Messages to check
/// once [startFromAfter] or more wait: "412 waiting. Start from a recent
/// date?"
class StartFromCard extends ConsumerWidget {
  const StartFromCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = ref.watch(sortFromProvider).value ?? const SortFrom();
    final w = _waiting(ref);
    final count =
        w.rows.where(from.asks).length + w.messages.where(from.asks).length;
    if (count < startFromAfter) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        key: const Key('start-from-card'),
        child: ListTile(
          title: Text('$count waiting. Start from a recent date?'),
          subtitle: const Text(
            'A lot to sort? Start from a recent date and leave the rest. '
            'Older items stay in totals and Activity.',
          ),
          trailing: TextButton(
            key: const Key('start-from-choose'),
            onPressed: () => showStartFromSheet(context),
            child: const Text('Choose'),
          ),
        ),
      ),
    );
  }
}

/// Opens "Start sorting from…".
Future<void> showStartFromSheet(BuildContext context) => showAppSheet<void>(
  context: context,
  builder: (_) => const StartFromSheet(),
);

enum _Choice { thisMonth, last30Days, monthPicked, everything }

/// This month, the last 30 days (the default), a month picked, or
/// everything, each with how many it leaves to sort.
class StartFromSheet extends ConsumerStatefulWidget {
  const StartFromSheet({super.key});

  @override
  ConsumerState<StartFromSheet> createState() => _StartFromSheetState();
}

class _StartFromSheetState extends ConsumerState<StartFromSheet> {
  var _choice = _Choice.last30Days;
  YearMonth? _picked;

  @override
  Widget build(BuildContext context) {
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final w = _waiting(ref);
    final all = w.rows.length + w.messages.length;
    CalendarDate? dayOf(_Choice c) => switch (c) {
      _Choice.thisMonth => today.yearMonth.firstDay,
      _Choice.last30Days => today.addDays(-30),
      _Choice.monthPicked => _picked?.firstDay,
      _Choice.everything => null,
    };
    int asked(CalendarDate? day) => day == null
        ? all
        : w.rows.where((d) => !d.isBefore(day)).length +
              w.messages.where((d) => !d.isBefore(day)).length;
    final day = dayOf(_choice);
    final leftRows = day == null
        ? 0
        : w.rows.where((d) => d.isBefore(day)).length;
    final setAside = day == null
        ? 0
        : w.messages.where((d) => d.isBefore(day)).length;
    String sub(_Choice c) {
      final d = dayOf(c);
      return switch (c) {
        _Choice.everything => 'All $all',
        _Choice.monthPicked when d == null => 'Any month you choose',
        _ => 'From ${shortDate(d!)} · ${asked(d)} to sort',
      };
    }

    final colors = PesaColors.of(context);
    final t = Theme.of(context).textTheme;
    return SheetBody(
      title: 'Start sorting from…',
      subtitle: 'Only items from this date on are asked about.',
      children: [
        Card(
          child: RadioGroup<_Choice>(
            groupValue: _choice,
            onChanged: (c) async {
              if (c == null) return;
              if (c == _Choice.monthPicked) {
                final picked = await pickDate(
                  context,
                  initialDate: DateTime(today.year, today.month),
                  firstDate: DateTime(today.year - 10),
                  lastDate: DateTime(today.year, today.month, today.day),
                );
                if (picked == null || !mounted) return;
                setState(() => _picked = YearMonth(picked.year, picked.month));
              }
              setState(() => _choice = c);
            },
            child: Column(
              children: [
                for (final (c, title) in const [
                  (_Choice.thisMonth, 'This month'),
                  (_Choice.last30Days, 'Last 30 days'),
                  (_Choice.monthPicked, 'A month I pick'),
                  (_Choice.everything, 'Everything'),
                ])
                  RadioListTile<_Choice>(
                    key: Key('start-from-${c.name}'),
                    value: c,
                    title: Text(title),
                    subtitle: Text(sub(c)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                LabelValueRow(label: 'Left as they are', value: '$leftRows'),
                const Divider(height: 1),
                LabelValueRow(label: 'Messages set aside', value: '$setAside'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Older items stay in your totals and in Activity, and you can sort '
          'them any time. Older messages to check are set aside, not deleted. '
          'Insights and suggestions learn nothing from them.',
          style: t.bodySmall!.copyWith(color: colors.textMuted),
        ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('start-from-go'),
          onPressed: _choice == _Choice.monthPicked && _picked == null
              ? null
              : () async {
                  final navigator = Navigator.of(context);
                  await ref.read(sortFromProvider.notifier).startFrom(day);
                  navigator.pop();
                },
          child: Text(
            day == null ? 'Sort everything' : 'Start from ${shortDate(day)}',
          ),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Not now'),
        ),
      ],
    );
  }
}

/// Profile › Sorting's rows for where sorting starts: the day (tap to
/// change), the messages set aside, and "Sort everything again".
class SortFromSettings extends ConsumerWidget {
  const SortFromSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final from = ref.watch(sortFromProvider).value ?? const SortFrom();
    final day = from.day;
    final setAside = [
      for (final m in ref.watch(waitingMessagesProvider))
        if (m.setAside) m,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                LabelValueRow(
                  key: const Key('sorting-starts-from'),
                  label: 'Sorting starts from',
                  detail:
                      'Older items: in totals and Activity, not asked about',
                  value: day == null
                      ? 'Everything'
                      : '${shortDate(day)} ${day.year}',
                  onTap: () => showStartFromSheet(context),
                ),
                const Divider(height: 1),
                LabelValueRow(
                  key: const Key('sorting-set-aside'),
                  label: 'Set aside messages',
                  value: '${setAside.length}',
                  onTap: setAside.isEmpty
                      ? null
                      : () => showAppSheet<void>(
                          context: context,
                          builder: (_) => const _SetAsideSheet(),
                        ),
                ),
              ],
            ),
          ),
        ),
        if (day != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('sort-everything-again'),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final skipped = ref.read(skippedKeysProvider);
                await ref.read(sortFromProvider.notifier).startFrom(null);
                await unskipItems(ref, skipped);
                showNoteOn(
                  messenger,
                  'Everything is back to sort.',
                  action: 'Undo',
                  onAction: () =>
                      ref.read(sortFromProvider.notifier).startFrom(day),
                );
              },
              child: const Text('Sort everything again'),
            ),
          ),
      ],
    );
  }
}

/// The messages set aside by date, each with Bring back.
class _SetAsideSheet extends ConsumerWidget {
  const _SetAsideSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final items = [
      for (final m in ref.watch(waitingMessagesProvider))
        if (m.setAside) m,
    ];
    return SheetBody(
      title: 'Set aside messages',
      subtitle: 'Not deleted. Bring one back to check it.',
      children: [
        GroupedSection(
          children: [
            for (final m in items)
              ListTile(
                title: Text('A message from ${m.sender}'),
                subtitle: Text(dayHeading(m.day, today: today)),
                trailing: TextButton(
                  key: Key('bring-back-${m.id}'),
                  onPressed: () =>
                      ref.read(sortFromProvider.notifier).bringBack(m.id),
                  child: const Text('Bring back'),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
