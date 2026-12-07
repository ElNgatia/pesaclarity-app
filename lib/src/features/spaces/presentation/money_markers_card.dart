import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/spaces/line_routing.dart';
import '../../../domain/spaces/money_markers.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../theme/pesa_colors.dart';

/// "Till" or "Paybill".
String _kindName(ChannelKind kind) =>
    kind == ChannelKind.paybill ? 'Paybill' : 'Till';

/// "Which money goes here?" for a business on a shared line (issue #149):
/// its tills and paybills, masked, its Pochi la Biashara, and [accounts]
/// below.
class MoneyMarkersCard extends StatelessWidget {
  const MoneyMarkersCard({
    required this.tills,
    required this.paybills,
    required this.pochi,
    required this.onAdd,
    required this.onRemove,
    required this.onPochi,
    this.accounts,
    super.key,
  });

  final List<String> tills;
  final List<String> paybills;
  final bool pochi;
  final void Function(ChannelKind kind, String number) onAdd;
  final void Function(ChannelKind kind, String number) onRemove;
  final ValueChanged<bool> onPochi;
  final Widget? accounts;

  Future<void> _add(BuildContext context) async {
    final added = await showAddMarkerSheet(
      context,
      tills: tills,
      paybills: paybills,
    );
    if (added != null) onAdd(added.$1, added.$2);
  }

  Future<void> _remove(
    BuildContext context,
    ChannelKind kind,
    String number,
  ) async {
    if (await showRemoveMarkerSheet(context, kind, number)) {
      onRemove(kind, number);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = PesaColors.of(context);
    final markers = [
      for (final t in tills) (ChannelKind.till, t),
      for (final p in paybills) (ChannelKind.paybill, p),
    ];
    final rows = <Widget>[
      for (final (kind, number) in markers)
        ListTile(
          key: Key('space-${kind.name}-$number'),
          title: Text('${_kindName(kind)} ${maskTill(number)}'),
          subtitle: Text(
            kind == ChannelKind.paybill
                ? 'Paybill payments'
                : 'Buy Goods payments',
          ),
          trailing: IconButton(
            key: Key('space-${kind.name}-remove-$number'),
            tooltip: 'Remove ${_kindName(kind)} ${maskTill(number)}',
            icon: const Icon(Icons.close),
            onPressed: () => _remove(context, kind, number),
          ),
        ),
      ListTile(
        key: const Key('space-marker-add'),
        title: Text(
          '+ Add a till or paybill',
          style: TextStyle(color: colors.link, fontWeight: FontWeight.w600),
        ),
        onTap: () => _add(context),
      ),
      SwitchListTile(
        key: const Key('space-pochi'),
        title: const Text('Pochi la Biashara'),
        subtitle: const Text("Payments to this line's Pochi"),
        value: pochi,
        onChanged: onPochi,
      ),
      ?accounts,
    ];
    return Card(
      child: Column(
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0) const Divider(height: 1),
            row,
          ],
        ],
      ),
    );
  }
}

/// "Add a number": a till or a paybill, 5 to 7 digits. Gives the kind and
/// number, or null when closed.
Future<(ChannelKind, String)?> showAddMarkerSheet(
  BuildContext context, {
  List<String> tills = const [],
  List<String> paybills = const [],
}) => showAppSheet<(ChannelKind, String)>(
  context: context,
  builder: (_) => _AddMarkerSheet(tills: tills, paybills: paybills),
);

/// "Remove Till 512 *** 4?": true when the owner removes it.
Future<bool> showRemoveMarkerSheet(
  BuildContext context,
  ChannelKind kind,
  String number,
) async =>
    await showAppSheet<bool>(
      context: context,
      builder: (context) => SheetBody(
        title: 'Remove ${_kindName(kind)} ${maskTill(number)}?',
        subtitle:
            'New payments to it will stay in Personal. Payments already '
            'here stay here; you can move them by hand.',
        children: [
          FilledButton(
            key: const Key('space-marker-remove-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const Key('space-marker-remove-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
        ],
      ),
    ) ??
    false;

class _AddMarkerSheet extends StatefulWidget {
  const _AddMarkerSheet({required this.tills, required this.paybills});

  final List<String> tills;
  final List<String> paybills;

  @override
  State<_AddMarkerSheet> createState() => _AddMarkerSheetState();
}

class _AddMarkerSheetState extends State<_AddMarkerSheet> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();
  var _kind = ChannelKind.till;

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _add() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop((_kind, _number.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final taken = _kind == ChannelKind.paybill ? widget.paybills : widget.tills;
    return Form(
      key: _form,
      child: SheetBody(
        title: 'Add a number',
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final kind in [ChannelKind.till, ChannelKind.paybill])
                ChoiceChip(
                  key: Key('space-marker-kind-${kind.name}'),
                  label: Text(_kindName(kind)),
                  selected: _kind == kind,
                  onSelected: (_) => setState(() => _kind = kind),
                ),
            ],
          ),
          const SizedBox(height: 16),
          LabeledField(
            label: 'Number',
            child: TextFormField(
              key: const Key('space-marker-number'),
              controller: _number,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                helperText: '5 to 7 digits, as on the M-Pesa message.',
                helperMaxLines: 3,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              validator: (v) {
                final t = v?.trim() ?? '';
                if (!isTillNumber(t)) return 'Enter 5 to 7 digits.';
                if (taken.contains(t)) {
                  return 'This ${_kindName(_kind).toLowerCase()} is added.';
                }
                return null;
              },
            ),
          ),
          // TODO(#149): an optional "Already on this phone · Move them" row
          // goes here once parsed transactions carry a till number; it
          // finds them with spaceForMarker.
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('space-marker-save'),
            onPressed: _add,
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}
