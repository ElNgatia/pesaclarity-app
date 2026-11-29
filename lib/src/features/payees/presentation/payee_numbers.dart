import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/widgets/beside_or_under.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/sections.dart';
import '../application/payee_merge.dart';
import 'same_person_sheet.dart';

/// A payee's numbers on its sheet: each with how many of its transactions
/// it reaches, and "Split off" on one that joined it by "Same person"; then
/// each payee or number of the same name on another number, with "Same
/// person?".
///
/// [onChanged] runs once they are made one or a number is split off: the
/// payee is then not what the sheet opened with.
class PayeeNumbersSection extends ConsumerWidget {
  const PayeeNumbersSection({
    required this.payeeId,
    required this.onChanged,
    super.key,
  });

  final int payeeId;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final numbers = ref.watch(payeeNumbersProvider(payeeId)).value;
    // The sheet's gap under the name, as without numbers.
    if (numbers == null || numbers.numbers.isEmpty) {
      return const SizedBox(height: 12);
    }
    final rows = [
      for (final n in numbers.numbers)
        _Row(
          title: numberLabel(n.number),
          subtitle: transactionCount(n.transactionCount),
          link: n.mergeId == null ? null : 'Split off',
          onTap: switch (n.mergeId) {
            final mergeId? => () async {
              final split = await askSplitOff(
                context,
                mergeId: mergeId,
                number: n.number,
                payeeName: numbers.payee.name,
              );
              if (split) onChanged();
            },
            null => null,
          },
        ),
      for (final other in numbers.namesakes)
        _Row(
          title: 'Also called ${other.name}',
          subtitle: partyLine(other),
          link: 'Same person?',
          onTap: () async {
            final offer = ref
                .read(payeeMergeActionsProvider)
                .onSheet(numbers.payee, other);
            if (offer == null) return;
            if (await askSamePerson(context, offer)) onChanged();
          },
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionLabel('Numbers', padding: EdgeInsets.only(bottom: 6)),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (final (i, row) in rows.indexed) ...[
                if (i > 0) const Divider(height: 1),
                row,
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
      ],
    );
  }
}

/// One row of the section: [link] beside its two lines, or under them at
/// larger text, so no word of either is broken over two lines.
class _Row extends StatelessWidget {
  const _Row({
    required this.title,
    required this.subtitle,
    this.link,
    this.onTap,
  });

  final String title;
  final String subtitle;
  final String? link;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final link = this.link;
    if (link == null) {
      return ListTile(title: Text(title), subtitle: Text(subtitle));
    }
    return ListTile(
      onTap: onTap,
      title: BesideOrUnder(
        gap: 16,
        lead: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title),
            Text(
              subtitle,
              style: Theme.of(context).listTileTheme.subtitleTextStyle,
            ),
          ],
        ),
        end: TrailingLink(link),
      ),
    );
  }
}
