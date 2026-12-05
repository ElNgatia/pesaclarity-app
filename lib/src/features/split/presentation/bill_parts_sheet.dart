import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/plan/plan_inputs.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../payees/presentation/category_picker.dart';
import '../application/split_providers.dart';

/// What the bill parts sheet says.
abstract final class BillPartsText {
  static const open = 'Parts';
  static String title(String bill) => 'Parts of $bill';
  static const subtitle =
      'Each part plans in its own category. One payment marks them all paid.';
  static const name = 'Name';
  static const amount = 'Amount';
  static const about = 'About, from the last 3 months';
  static const aboutDetail = 'For amounts that change, such as water.';
  static const add = 'Add a part';
  static const save = 'Save parts';
  static const remove = 'Make it one amount';
  static String removePart(int n) => 'Remove part $n';
}

/// Opens the parts of bill [recurringId], named [billName].
Future<void> showBillPartsSheet(
  BuildContext context, {
  required int recurringId,
  required String billName,
}) async {
  final parts = await ProviderScope.containerOf(context)
      .read(splitActionsProvider)
      .billParts(recurringId);
  if (!context.mounted) return;
  await showAppSheet<void>(
    context: context,
    builder: (context) => BillPartsForm(
      recurringId: recurringId,
      billName: billName,
      parts: parts,
    ),
  );
}

class _PartDraft {
  _PartDraft([BillPart? part])
    : name = TextEditingController(text: part?.name ?? ''),
      amount = TextEditingController(
        text: part == null
            ? ''
            : formatMoney(Money(part.amountMinor), withCurrency: false),
      ),
      categoryId = part?.categoryId,
      isAbout = part?.isAbout ?? false;

  final TextEditingController name;
  final TextEditingController amount;
  int? categoryId;
  bool isAbout;
}

class BillPartsForm extends ConsumerStatefulWidget {
  const BillPartsForm({
    required this.recurringId,
    required this.billName,
    required this.parts,
    super.key,
  });

  final int recurringId;
  final String billName;
  final List<BillPart> parts;

  @override
  ConsumerState<BillPartsForm> createState() => _BillPartsFormState();
}

class _BillPartsFormState extends ConsumerState<BillPartsForm> {
  final _formKey = GlobalKey<FormState>();
  late final List<_PartDraft> _drafts = widget.parts.isEmpty
      ? [_PartDraft(), _PartDraft()]
      : [for (final p in widget.parts) _PartDraft(p)];

  @override
  void dispose() {
    for (final d in _drafts) {
      d.name.dispose();
      d.amount.dispose();
    }
    super.dispose();
  }

  Future<void> _save(List<BillPart> parts) async {
    final navigator = Navigator.of(context);
    await ref
        .read(splitActionsProvider)
        .saveBillParts(widget.recurringId, parts);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Form(
      key: _formKey,
      child: SheetBody(
        title: BillPartsText.title(widget.billName),
        subtitle: BillPartsText.subtitle,
        children: [
          for (var i = 0; i < _drafts.length; i++) ...[
            if (i > 0) const Divider(height: 32),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: LabeledField(
                    label: BillPartsText.name,
                    child: TextFormField(
                      key: Key('bill-part-name-$i'),
                      controller: _drafts[i].name,
                      textCapitalization: TextCapitalization.sentences,
                      validator: (v) => (v ?? '').trim().isEmpty
                          ? 'Enter a name, such as Water.'
                          : null,
                    ),
                  ),
                ),
                if (_drafts.length > 2)
                  IconButton(
                    tooltip: BillPartsText.removePart(i + 1),
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _drafts.removeAt(i)),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            AmountField(
              key: Key('bill-part-amount-$i'),
              controller: _drafts[i].amount,
              label: BillPartsText.amount,
            ),
            const SizedBox(height: 12),
            CategorySelectorField(
              selectedId: _drafts[i].categoryId,
              topLevelOnly: true,
              onChanged: (v) => setState(() => _drafts[i].categoryId = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(BillPartsText.about),
              subtitle: const Text(BillPartsText.aboutDetail),
              value: _drafts[i].isAbout,
              onChanged: (v) => setState(() => _drafts[i].isAbout = v),
            ),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Icons.add),
              label: const Text(BillPartsText.add),
              onPressed: () => setState(() => _drafts.add(_PartDraft())),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('bill-parts-save'),
            onPressed: () {
              if (!_formKey.currentState!.validate()) return;
              _save([
                for (final d in _drafts)
                  BillPart(
                    name: d.name.text.trim(),
                    categoryId: d.categoryId,
                    amountMinor: AmountField.amountFrom(d.amount.text) ?? 0,
                    isAbout: d.isAbout,
                  ),
              ]);
            },
            child: const Text(BillPartsText.save),
          ),
          if (widget.parts.isNotEmpty)
            TextButton(
              onPressed: () => _save(const []),
              child: const Text(BillPartsText.remove),
            ),
        ],
      ),
    );
  }
}
