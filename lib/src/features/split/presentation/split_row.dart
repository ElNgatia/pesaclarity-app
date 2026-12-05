import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/ledger/ledger_entry.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/pesa_colors.dart';
import '../application/split_providers.dart';
import 'split_screen.dart';

/// "Rent + Water": a split payment's parts by name, as its Activity row
/// says them.
String splitTitle(List<LedgerEntry> parts, String Function(LedgerEntry) name) =>
    parts.map(name).join(' + ');

/// A split payment's Activity row: one row that stays tidy until tapped,
/// then opens to its parts with Edit split and Undo split. [header] draws
/// the row itself, given what a tap on it does.
class SplitActivityRow extends ConsumerStatefulWidget {
  const SplitActivityRow({
    required this.id,
    required this.parts,
    required this.partName,
    required this.partAmount,
    required this.header,
    super.key,
  });

  final int id;
  final List<LedgerEntry> parts;

  /// "Rent · Housing".
  final String Function(LedgerEntry) partName;

  /// The part's amount as the row shows amounts.
  final String Function(LedgerEntry) partAmount;
  final Widget Function(VoidCallback onTap) header;

  @override
  ConsumerState<SplitActivityRow> createState() => _SplitActivityRowState();
}

class _SplitActivityRowState extends ConsumerState<SplitActivityRow> {
  var _open = false;

  Future<void> _undo() async {
    final messenger = ScaffoldMessenger.of(context);
    await ref.read(splitActionsProvider).undo(widget.id);
    showNoteOn(messenger, SplitText.undone);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final row = Semantics(
      expanded: _open,
      child: widget.header(() => setState(() => _open = !_open)),
    );
    if (!_open) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        row,
        Container(
          key: Key('split-parts-${widget.id}'),
          margin: const EdgeInsetsDirectional.only(start: 18, bottom: 8),
          padding: const EdgeInsetsDirectional.only(start: 14),
          decoration: BoxDecoration(
            border: BorderDirectional(
              start: BorderSide(color: colors.border, width: 2),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final part in widget.parts)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.partName(part),
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        widget.partAmount(part),
                        style: AppTypography.rowAmount(
                          theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    key: Key('split-edit-${widget.id}'),
                    onPressed: () => openSplit(context, widget.id),
                    child: const Text(SplitText.editSplit),
                  ),
                  TextButton(
                    key: Key('split-undo-${widget.id}'),
                    onPressed: _undo,
                    child: const Text(SplitText.undoSplit),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
