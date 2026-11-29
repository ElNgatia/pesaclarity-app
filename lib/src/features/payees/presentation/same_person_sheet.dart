import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/categories/default_categories.dart';
import '../../../domain/enums.dart';
import '../../../domain/payees/payee_identifier.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../application/payee_merge.dart';

/// A number as a payee's numbers show it: a phone as `0700 ••• 001`, as an
/// M-Pesa line shows it; a till, paybill or account by its whole label.
String numberLabel(PayeeIdentifier number) =>
    number.kind == PayeeIdentifierKind.phone ? number.shortLabel : number.label;

/// "1 transaction", "5 transactions".
String transactionCount(int count) =>
    count == 1 ? '1 transaction' : '$count transactions';

/// One side of "Same person?" under its name: its numbers, how many
/// transactions and its category, as `0700 ••• 001 · 5 transactions ·
/// Rent and housing`.
String partyLine(PayeeParty party) => [
  party.numbers.map(numberLabel).join(', '),
  transactionCount(party.transactionCount),
  party.categoryName ?? uncategorisedName,
].join(' · ');

/// What "Same person" does, as the sheet says it.
String samePersonWords(PayeeMergePlan plan) {
  final takes = plan.categoryName == null
      ? 'Their transactions show together'
      : 'Their transactions show together and take ${plan.categoryName}';
  return 'If they are, both numbers become one payee, ${plan.name}. $takes, '
      'and so do new messages from either number.';
}

/// Asks whether [offer]'s two are one person. "Same person" makes them one
/// payee and says so, with Undo; "Someone else" keeps them two, remembers
/// it, and runs [otherwise]. Returns whether they were made one.
Future<bool> askSamePerson(
  BuildContext context,
  SamePersonOffer offer, {
  VoidCallback? otherwise,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final actions = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(payeeMergeActionsProvider);
  final answer = await showAppSheet<_Answer>(
    context: context,
    builder: (context) => SamePersonSheet(offer: offer),
  );
  switch (answer) {
    case _Merged(:final merged):
      if (messenger != null) {
        showNoteOn(
          messenger,
          '${merged.payeeName} now has ${merged.numberCount} numbers.',
          action: 'Undo',
          onAction: () async {
            await actions.split(merged.mergeId);
            showNoteOn(messenger, 'Put back as it was.');
          },
        );
      }
      return true;
    case _SomeoneElse():
      otherwise?.call();
      return false;
    case null:
      return false;
  }
}

sealed class _Answer {
  const _Answer();
}

class _Merged extends _Answer {
  const _Merged(this.merged);

  final PayeeMerged merged;
}

class _SomeoneElse extends _Answer {
  const _SomeoneElse();
}

/// "Same person?": the two payees of one name, each with its number, how
/// many transactions and its category, and what making them one does.
class SamePersonSheet extends ConsumerStatefulWidget {
  const SamePersonSheet({required this.offer, super.key});

  final SamePersonOffer offer;

  @override
  ConsumerState<SamePersonSheet> createState() => _SamePersonSheetState();
}

class _SamePersonSheetState extends ConsumerState<SamePersonSheet> {
  var _busy = false;

  Future<void> _answer(Future<_Answer> Function() answer) async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    try {
      final result = await answer();
      navigator.pop(result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final offer = widget.offer;
    final actions = ref.read(payeeMergeActionsProvider);
    return SheetBody(
      title: 'Same person?',
      subtitle:
          'Two payees are called ${offer.plan.name}. Only you know if they '
          'are one person.',
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (i, party) in [
                offer.other,
                offer.current,
              ].indexed) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  title: Text(party.name),
                  subtitle: Text(partyLine(party)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(samePersonWords(offer.plan), style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        Text(
          'You can split them again from the payee.',
          style: theme.textTheme.bodyMedium!.copyWith(
            color: PesaColors.of(context).textMuted,
          ),
        ),
        const SizedBox(height: 20),
        ButtonPair(
          primary: FilledButton(
            key: const Key('same-person'),
            onPressed: _busy
                ? null
                : () => _answer(
                    () async => _Merged(await actions.samePerson(offer)),
                  ),
            child: const Text('Same person'),
          ),
          secondary: OutlinedButton(
            key: const Key('someone-else'),
            onPressed: _busy
                ? null
                : () => _answer(() async {
                    await actions.someoneElse(offer);
                    return const _SomeoneElse();
                  }),
            child: const Text('Someone else'),
          ),
        ),
      ],
    );
  }
}

/// Asks before splitting [number] off payee [payeeName], merge [mergeId],
/// and splits it: what joined has what it had again. Returns whether it
/// was split.
Future<bool> askSplitOff(
  BuildContext context, {
  required int mergeId,
  required PayeeIdentifier number,
  required String payeeName,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final split = await showAppSheet<bool>(
    context: context,
    builder: (context) => SplitOffSheet(mergeId: mergeId, number: number),
  );
  if (split != true) return false;
  if (messenger != null) {
    showNoteOn(messenger, '${numberLabel(number)} is no longer $payeeName.');
  }
  return true;
}

/// What splitting a number off puts back, as the sheet says it: where its
/// transactions go, and the category they then take.
String splitOffWords(PayeeSplit split) {
  final one = split.transactionCount == 1;
  final its =
      'Its ${transactionCount(split.transactionCount)} '
      '${one ? 'goes' : 'go'} back to';
  final goes = split.formerWasPayee
      ? '$its ${split.formerName}, a payee of its own again.'
      : '$its the name ${one ? 'its message prints' : 'their messages print'}, '
            '${split.formerName}, to be named again.';
  final now = split.categoryName;
  final before = split.formerCategoryName;
  final category = now == null
      ? null
      : before == now
      ? '${one ? 'It stays' : 'They stay'} $now.'
      : before == null
      ? 'A category you set on one transaction stays; the rest no longer '
            'take $now.'
      : 'A category you set on one transaction stays; the rest take $before '
            'again.';
  return category == null ? goes : '$goes $category';
}

/// "Split off 0700 ••• 002?": what splitting [number] off its payee, merge
/// [mergeId], puts back.
class SplitOffSheet extends ConsumerStatefulWidget {
  const SplitOffSheet({required this.mergeId, required this.number, super.key});

  final int mergeId;
  final PayeeIdentifier number;

  @override
  ConsumerState<SplitOffSheet> createState() => _SplitOffSheetState();
}

class _SplitOffSheetState extends ConsumerState<SplitOffSheet> {
  var _busy = false;

  Future<void> _split() async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    try {
      await ref.read(payeeMergeActionsProvider).split(widget.mergeId);
      navigator.pop(true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = 'Split off ${numberLabel(widget.number)}?';
    return switch (ref.watch(payeeSplitProvider(widget.mergeId))) {
      AsyncData(value: final split?) => SheetBody(
        title: title,
        subtitle: 'It stops being ${split.payeeName}.',
        children: [
          Text(
            splitOffWords(split),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 20),
          ButtonPair(
            primary: FilledButton(
              key: const Key('split-off'),
              onPressed: _busy ? null : _split,
              child: const Text('Split off'),
            ),
            secondary: OutlinedButton(
              onPressed: _busy ? null : () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
          ),
        ],
      ),
      AsyncData() => SheetBody(
        title: title,
        children: const [Text('It is split off already.')],
      ),
      AsyncError() => SheetBody(
        title: title,
        children: const [Text('This could not load. Close it and try again.')],
      ),
      _ => const SizedBox(height: 160, child: LoadingView()),
    };
  }
}
