import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/categories/category_info.dart';
import '../../../domain/enums.dart';
import '../../../domain/export/export_tables.dart' show kindLabel;
import '../../../domain/ledger/transaction_detail.dart';
import '../../../domain/split/split_payment.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../shared/widgets/selector_field.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../activity/application/activity_providers.dart';
import '../../payees/application/payee_providers.dart';
import '../../payees/presentation/category_picker.dart';
import '../../spaces/application/spaces_providers.dart';
import '../application/split_providers.dart';
import 'remember_split_sheet.dart';

/// What the split screen says.
abstract final class SplitText {
  static const title = 'Split';
  static const action = 'Split';
  static const addPart = 'Add a part';
  static const leftToSplit = 'Left to split';
  static const save = 'Save split';
  static const footnote =
      'Each part can have its own category, note, or go to another space. '
      'Fees stay a fee.';
  static const partName = 'Part';
  static const partHint = 'Such as Water';
  static const amount = 'Amount';
  static const category = 'Category';
  static const space = 'Space';
  static const thisSpace = 'This space';
  static const chooseCategory = 'Choose';
  static const noCategory = 'Give every part a category.';
  static const notBalanced = 'The parts must add up to the payment.';
  static const saved = 'Split saved.';
  static const undone = 'Split undone. It counts whole again.';
  static const editSplit = 'Edit split';
  static const undoSplit = 'Undo split';
  static const partOfSplit = 'part of a split';
  static const chip = 'Split';

  static String paidTo(String name, String day) => 'Paid to $name · $day';
  static String fee(String fee, String how) => 'Fee $fee · $how';
  static String removePart(int n) => 'Remove part $n';
}

/// Opens the split screen for transaction [id].
Future<void> openSplit(BuildContext context, int id) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => SplitScreen(transactionId: id)));

/// "Split one payment": its parts, each with an amount and a category,
/// and what is left to split until they add up.
class SplitScreen extends ConsumerWidget {
  const SplitScreen({required this.transactionId, super.key});

  final int transactionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(transactionDetailProvider(transactionId));
    final parts = ref.watch(transactionPartsProvider(transactionId));
    return Scaffold(
      appBar: AppBar(title: const Text(SplitText.title)),
      body: switch ((detail, parts)) {
        (AsyncData(value: final d?), AsyncData(value: final p)) => _SplitForm(
          detail: d,
          parts: p,
        ),
        (AsyncError(), _) || (_, AsyncError()) => ErrorView(
          'This payment could not load.',
          onRetry: () =>
              ref.invalidate(transactionDetailProvider(transactionId)),
        ),
        (AsyncData(value: null), _) => const EmptyNote('This payment is gone.'),
        _ => const LoadingView(),
      },
    );
  }
}

class _Draft {
  _Draft({int? amountMinor, this.categoryId, String? note, this.spaceId})
    : note = TextEditingController(text: note ?? ''),
      amount = TextEditingController(
        text: amountMinor == null || amountMinor == 0
            ? ''
            : formatMoney(Money(amountMinor), withCurrency: false),
      );

  final TextEditingController note;
  final TextEditingController amount;
  int? categoryId;
  String? spaceId;

  int get amountMinor => AmountField.amountFrom(amount.text) ?? 0;

  TransactionPart get part => TransactionPart(
    amountMinor: amountMinor,
    categoryId: categoryId,
    note: note.text.trim().isEmpty ? null : note.text.trim(),
    spaceId: spaceId,
  );

  void dispose() {
    note.dispose();
    amount.dispose();
  }
}

class _SplitForm extends ConsumerStatefulWidget {
  const _SplitForm({required this.detail, required this.parts});

  final TransactionDetail detail;
  final List<TransactionPart> parts;

  @override
  ConsumerState<_SplitForm> createState() => _SplitFormState();
}

class _SplitFormState extends ConsumerState<_SplitForm> {
  late final List<_Draft> _drafts;
  String? _problem;
  var _saving = false;

  int get _total => widget.detail.record.amountMinor;

  @override
  void initState() {
    super.initState();
    final own = widget.detail.category?.id;
    _drafts = widget.parts.isNotEmpty
        ? [
            for (final p in widget.parts)
              _Draft(
                amountMinor: p.amountMinor,
                categoryId: p.categoryId,
                note: p.note,
                spaceId: p.spaceId,
              ),
          ]
        : [
            _Draft(
              amountMinor: _total,
              categoryId: own,
              note: widget.detail.category?.name,
            ),
            _Draft(),
          ];
  }

  @override
  void dispose() {
    for (final d in _drafts) {
      d.dispose();
    }
    super.dispose();
  }

  List<TransactionPart> get _parts => [for (final d in _drafts) d.part];

  Future<void> _pick(_Draft draft) async {
    final choice = await pickCategory(
      context,
      selectedId: draft.categoryId,
      allowType: (t) => t != CategoryType.income,
    );
    if (choice is ChosenCategory && mounted) {
      setState(() => draft.categoryId = choice.id);
    }
  }

  Future<void> _save() async {
    final parts = _parts;
    final problem = checkSplit(_total, parts);
    if (problem != null) {
      setState(
        () => _problem = problem == SplitProblem.noCategory
            ? SplitText.noCategory
            : SplitText.notBalanced,
      );
      return;
    }
    setState(() {
      _problem = null;
      _saving = true;
    });
    final navigator = Navigator.of(context);
    final actions = ref.read(splitActionsProvider);
    await actions.save(widget.detail.record.id, parts);
    final payee = widget.detail.payee;
    if (payee != null && mounted) {
      final known = await ref.read(splitRuleProvider(payee.id).future);
      if (known == null && mounted) {
        final categories =
            ref.read(activityCategoryInfosProvider).value ?? const {};
        final rule = await showRememberSplit(
          context,
          payeeName: payee.displayName,
          totalMinor: _total,
          parts: parts,
          names: [for (final p in parts) splitPartName(p, categories)],
        );
        if (rule != null) await actions.remember(payee.id, rule);
      }
    }
    if (!navigator.mounted) return;
    navigator.pop();
    showNote(navigator.context, SplitText.saved);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final muted = theme.textTheme.bodyMedium!.copyWith(color: colors.textMuted);
    final r = widget.detail.record;
    final categories =
        ref.watch(activityCategoryInfosProvider).value ?? const {};
    final spaces = ref.watch(spacesProvider).value ?? const [];
    final here = ref.watch(activeSpaceProvider).id;
    final others = [
      for (final s in spaces)
        if (s.id != here) s,
    ];
    final left = leftToSplit(_total, _parts);
    final name =
        widget.detail.payee?.displayName ??
        r.counterpartyName ??
        kindLabel(r.kind ?? TransactionKind.bank);
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Layout.gutter,
        8,
        Layout.gutter,
        Layout.screenBottom,
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Layout.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  SplitText.paidTo(
                    name,
                    shortDate(CalendarDate.local(r.occurredAt)),
                  ),
                  style: muted,
                ),
                Text(
                  shownMoney(context, _total, currency: r.currency),
                  style: AppTypography.headlineFigure(
                    theme.colorScheme.onSurface,
                  ),
                ),
                Text(
                  SplitText.fee(
                    shownMoney(context, r.feeMinor, currency: r.currency),
                    r.kind == null
                        ? widget.detail.account.name
                        : '${widget.detail.account.name} ${kindLabel(r.kind!).toLowerCase()}',
                  ),
                  style: muted,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Layout.cardGap),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Layout.cardPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _drafts.length; i++) ...[
                  if (i > 0) const Divider(height: 32),
                  _PartFields(
                    key: Key('split-part-$i'),
                    index: i,
                    draft: _drafts[i],
                    currency: r.currency,
                    categoryName: categories[_drafts[i].categoryId]?.name,
                    spaces: [
                      (null, SplitText.thisSpace),
                      for (final s in others) (s.id, s.name),
                    ],
                    onChanged: () => setState(() {}),
                    onCategory: () => _pick(_drafts[i]),
                    onRemove: _drafts.length <= 2
                        ? null
                        : () => setState(() => _drafts.removeAt(i).dispose()),
                  ),
                ],
                const Divider(height: 24),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    key: const Key('split-add-part'),
                    icon: const Icon(Icons.add),
                    label: const Text(SplitText.addPart),
                    onPressed: () => setState(() {
                      _drafts.add(_Draft(amountMinor: left > 0 ? left : null));
                    }),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: Layout.cardGap),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Layout.cardPadding),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    SplitText.leftToSplit,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                Flexible(
                  child: Text(
                    left == 0
                        ? '0 ✓'
                        : shownMoney(context, left, currency: r.currency),
                    key: const Key('split-left'),
                    textAlign: TextAlign.end,
                    style: AppTypography.rowAmount(
                      left == 0 ? colors.successText : colors.warningOnSoft,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_problem case final problem?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              problem,
              key: const Key('split-problem'),
              style: theme.textTheme.bodyMedium!.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('split-save'),
          onPressed: _saving ? null : _save,
          child: const Text(SplitText.save),
        ),
        const SizedBox(height: 12),
        Text(SplitText.footnote, style: muted),
      ],
    );
  }
}

/// A part as Activity and the remember sheet name it: its note, else its
/// category, else "Part".
String splitPartName(TransactionPart part, Map<int, CategoryInfo> categories) =>
    part.note ?? categories[part.categoryId]?.name ?? SplitText.partName;

class _PartFields extends StatelessWidget {
  const _PartFields({
    required this.index,
    required this.draft,
    required this.currency,
    required this.categoryName,
    required this.spaces,
    required this.onChanged,
    required this.onCategory,
    required this.onRemove,
    super.key,
  });

  final int index;
  final _Draft draft;
  final String currency;
  final String? categoryName;
  final List<(String?, String)> spaces;
  final VoidCallback onChanged;
  final VoidCallback onCategory;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: LabeledField(
                label: SplitText.partName,
                child: TextField(
                  controller: draft.note,
                  decoration: const InputDecoration(
                    hintText: SplitText.partHint,
                  ),
                  onChanged: (_) => onChanged(),
                ),
              ),
            ),
            if (onRemove != null)
              IconButton(
                tooltip: SplitText.removePart(index + 1),
                icon: const Icon(Icons.close),
                onPressed: onRemove,
              ),
          ],
        ),
        const SizedBox(height: 12),
        AmountField(
          controller: draft.amount,
          label: SplitText.amount,
          currency: currency,
          allowZero: true,
          onChanged: (_) => onChanged(),
        ),
        const SizedBox(height: 12),
        SelectorField(
          label: SplitText.category,
          value: categoryName ?? SplitText.chooseCategory,
          onTap: onCategory,
        ),
        if (spaces.length > 1) ...[
          const SizedBox(height: 12),
          SelectorField(
            label: SplitText.space,
            value: spaces.firstWhere((s) => s.$1 == draft.spaceId).$2,
            onTap: () async {
              final next = await showAppSheet<(String?, String)>(
                context: context,
                builder: (context) => SheetBody(
                  title: SplitText.space,
                  children: [
                    for (final s in spaces)
                      ListTile(
                        title: Text(s.$2),
                        selected: s.$1 == draft.spaceId,
                        onTap: () => Navigator.of(context).pop(s),
                      ),
                  ],
                ),
              );
              if (next != null) {
                draft.spaceId = next.$1;
                onChanged();
              }
            },
          ),
        ],
      ],
    );
  }
}
