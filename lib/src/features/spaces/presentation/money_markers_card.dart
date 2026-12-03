import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/spaces/money_markers.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../theme/pesa_colors.dart';

/// "Which money goes here?" for a business on a shared line (issue #149):
/// its till numbers, masked, its Pochi la Biashara, and [accounts] below.
class MoneyMarkersCard extends StatelessWidget {
  const MoneyMarkersCard({
    required this.tills,
    required this.pochi,
    required this.onChanged,
    this.accounts,
    super.key,
  });

  final List<String> tills;
  final bool pochi;
  final void Function(List<String> tills, bool pochi) onChanged;
  final Widget? accounts;

  Future<void> _addTill(BuildContext context) async {
    final till = await showAppSheet<String>(
      context: context,
      builder: (_) => _AddTillSheet(taken: tills),
    );
    if (till != null) onChanged([...tills, till], pochi);
  }

  @override
  Widget build(BuildContext context) {
    final colors = PesaColors.of(context);
    final rows = <Widget>[
      for (final till in tills)
        ListTile(
          key: Key('space-till-$till'),
          title: Text('Till ${maskTill(till)}'),
          subtitle: const Text('Buy Goods payments'),
          trailing: IconButton(
            key: Key('space-till-remove-$till'),
            tooltip: 'Remove till ${maskTill(till)}',
            icon: const Icon(Icons.close),
            onPressed: () =>
                onChanged([...tills.where((t) => t != till)], pochi),
          ),
        ),
      ListTile(
        key: const Key('space-till-add'),
        title: Text(
          '+ Add a till number',
          style: TextStyle(color: colors.link, fontWeight: FontWeight.w600),
        ),
        onTap: () => _addTill(context),
      ),
      SwitchListTile(
        key: const Key('space-pochi'),
        title: const Text('Pochi la Biashara'),
        subtitle: const Text("Payments to this line's Pochi"),
        value: pochi,
        onChanged: (v) => onChanged(tills, v),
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

/// "Add a till number": 5 to 7 digits. Pops with the number.
class _AddTillSheet extends StatefulWidget {
  const _AddTillSheet({required this.taken});

  final List<String> taken;

  @override
  State<_AddTillSheet> createState() => _AddTillSheetState();
}

class _AddTillSheetState extends State<_AddTillSheet> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  void _add() {
    if (!(_form.currentState?.validate() ?? false)) return;
    Navigator.of(context).pop(_number.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _form,
      child: SheetBody(
        title: 'Add a till number',
        subtitle:
            'The Buy Goods till customers pay into. Found on your till '
            'sticker.',
        children: [
          LabeledField(
            label: 'Till number',
            child: TextFormField(
              key: const Key('space-till-number'),
              controller: _number,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(7),
              ],
              validator: (v) {
                final t = v?.trim() ?? '';
                if (!isTillNumber(t)) return 'Enter 5 to 7 digits.';
                if (widget.taken.contains(t)) return 'This till is added.';
                return null;
              },
            ),
          ),
          // TODO(#149): an optional "Already on this phone · Move them" row
          // goes here once parsed transactions carry a till number; it
          // finds them with spaceForMarker.
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('space-till-save'),
            onPressed: _add,
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }
}
