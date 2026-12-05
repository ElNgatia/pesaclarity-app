import 'package:material_ui/material_ui.dart';

import '../../../domain/tax/tax_pack.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../theme/layout.dart';

/// Null when [text] is a whole number from 1 to [max]; else what to fix.
/// Empty is fine when [optional].
String? wholeNumberError(String? text, {bool optional = false, int max = 31}) {
  final t = (text ?? '').trim();
  if (t.isEmpty) return optional ? null : 'Enter a number.';
  final n = int.tryParse(t);
  if (n == null || n <= 0 || n > max) return 'Enter a number from 1 to $max.';
  return null;
}

/// A percentage typed as `5` or `2.5`, in basis points; null when it is
/// not one.
BasisPoints? percentFrom(String text) {
  final v = double.tryParse(text.trim().replaceFirst('%', ''));
  return v == null ? null : (v * 100).round();
}

/// A rate kept in basis points, as typed: `5`, `2.5`.
String percentText(BasisPoints? rate, {String empty = '5'}) =>
    rate == null ? empty : rateText(rate).replaceFirst('%', '');

/// Whether the client deducts withholding tax, and at what rate: a
/// contract's or a job's.
class WithholdingFields extends StatelessWidget {
  const WithholdingFields({
    required this.withholds,
    required this.onChanged,
    required this.rate,
    required this.keyPrefix,
    super.key,
  });

  final bool withholds;
  final ValueChanged<bool> onChanged;
  final TextEditingController rate;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      GroupedSection(
        header: 'Invoice',
        children: [
          SwitchListTile.adaptive(
            key: Key('$keyPrefix-withholds'),
            value: withholds,
            onChanged: onChanged,
            title: const Text('Client deducts withholding tax'),
          ),
        ],
      ),
      if (withholds) ...[
        const SizedBox(height: 12),
        LabeledField(
          label: 'Withholding rate, %',
          child: TextFormField(
            key: Key('$keyPrefix-withholding'),
            controller: rate,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (t) {
              final v = double.tryParse((t ?? '').trim());
              return v == null || v <= 0 || v >= 100
                  ? 'Enter a rate, such as 5.'
                  : null;
            },
          ),
        ),
      ],
    ],
  );
}

/// A whole number field, such as days or hours.
class WholeField extends StatelessWidget {
  const WholeField({
    required this.label,
    required this.controller,
    this.max = 31,
    this.optional = false,
    this.validator,
    this.fieldKey,
    super.key,
  });

  final Key? fieldKey;
  final String label;
  final TextEditingController controller;
  final int max;
  final bool optional;

  /// Checked after the number itself.
  final String? Function(String? text)? validator;

  @override
  Widget build(BuildContext context) => LabeledField(
    label: label,
    child: TextFormField(
      key: fieldKey,
      controller: controller,
      keyboardType: TextInputType.number,
      validator: (t) =>
          wholeNumberError(t, optional: optional, max: max) ??
          validator?.call(t),
    ),
  );
}

/// A contract's or a job's form: a screen of fields under [title].
class TermsForm extends StatelessWidget {
  const TermsForm({
    required this.title,
    required this.formKey,
    required this.children,
    super.key,
  });

  final String title;
  final GlobalKey<FormState> formKey;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Form(
      key: formKey,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          Layout.gutter,
          8,
          Layout.gutter,
          Layout.screenBottom,
        ),
        children: children,
      ),
    ),
  );
}

/// The client a contract or a job is with.
class ClientField extends StatelessWidget {
  const ClientField({
    required this.controller,
    required this.fieldKey,
    required this.example,
    super.key,
  });

  final TextEditingController controller;
  final Key fieldKey;

  /// Such as `Darkzel Solutions Ltd`, for the note when it is empty.
  final String example;

  @override
  Widget build(BuildContext context) => LabeledField(
    label: 'Client',
    child: TextFormField(
      key: fieldKey,
      controller: controller,
      textCapitalization: TextCapitalization.words,
      validator: (t) => (t ?? '').trim().isEmpty
          ? 'Enter the client, such as $example.'
          : null,
    ),
  );
}

/// A three-letter currency code, such as USD or KES.
class CurrencyField extends StatelessWidget {
  const CurrencyField({
    required this.controller,
    required this.fieldKey,
    required this.onChanged,
    super.key,
  });

  final TextEditingController controller;
  final Key fieldKey;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => LabeledField(
    label: 'Currency',
    child: TextFormField(
      key: fieldKey,
      controller: controller,
      textCapitalization: TextCapitalization.characters,
      onChanged: onChanged,
      validator: (t) => RegExp(r'^[A-Za-z]{3}$').hasMatch((t ?? '').trim())
          ? null
          : 'Enter a currency code, such as USD or KES.',
    ),
  );
}
