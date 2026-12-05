import 'package:material_ui/material_ui.dart';

import '../../../domain/insights/spending_patterns.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/marks.dart';
import '../../../theme/pesa_colors.dart';

/// Under Activity's search field: while typing, the payees the search could
/// mean, with how often they were paid, and how many notes hold it; with
/// the field empty, the most paid payees as searches to try. Picking one
/// searches for it.
class SearchSuggestions extends StatelessWidget {
  const SearchSuggestions({
    required this.entries,
    required this.query,
    required this.onPick,
    super.key,
  });

  final List<LedgerEntry> entries;
  final String query;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall!.copyWith(
      color: PesaColors.of(context).textMuted,
    );
    final q = query.trim();
    final payees = payeeSuggestions(entries, query: q);
    if (q.isEmpty) {
      if (payees.isEmpty) return const SizedBox.shrink();
      return Padding(
        key: const Key('search-try'),
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Try', style: muted),
            for (final p in payees)
              ActionChip(
                key: Key('search-try-${p.name}'),
                label: Text(p.name),
                onPressed: () => onPick(p.name),
              ),
          ],
        ),
      );
    }
    // Once a payee is picked, the list itself is the answer.
    if (payees.length == 1 &&
        payees.single.name.toLowerCase() == q.toLowerCase()) {
      return const SizedBox.shrink();
    }
    final notes = noteMatches(entries, q);
    if (payees.isEmpty && notes == 0) return const SizedBox.shrink();
    return Card(
      key: const Key('search-suggestions'),
      margin: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          for (final p in payees)
            ListTile(
              key: Key('search-payee-${p.name}'),
              leading: InitialsBadge(initialsOf(p.name)),
              title: Text(p.name),
              subtitle: Text(
                [
                  '${p.count} ${p.count == 1 ? 'payment' : 'payments'}',
                  if (p.totalMinor > 0) shownMoney(context, p.totalMinor),
                ].join(' · '),
              ),
              onTap: () => onPick(p.name),
            ),
          if (notes > 0)
            ListTile(
              key: const Key('search-notes'),
              leading: const IconBadge(Icons.edit_note),
              title: Text('"$q" in notes'),
              subtitle: Text('$notes ${notes == 1 ? 'match' : 'matches'}'),
            ),
        ],
      ),
    );
  }
}
