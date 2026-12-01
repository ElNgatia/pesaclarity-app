import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/tags/tag_totals.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../theme/pesa_colors.dart';
import '../application/payee_actions.dart';
import '../application/payee_providers.dart';

/// The tags on one transaction: remove any, add new ones or reuse earlier
/// ones. A transaction can carry any number of tags.
class TransactionTagsEditor extends ConsumerStatefulWidget {
  const TransactionTagsEditor({required this.transactionId, super.key});

  final int transactionId;

  @override
  ConsumerState<TransactionTagsEditor> createState() =>
      _TransactionTagsEditorState();
}

class _TransactionTagsEditorState extends ConsumerState<TransactionTagsEditor> {
  final _input = TextEditingController();

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _add(String name) async {
    if (cleanTagName(name) == null) return;
    await addTag(ref, widget.transactionId, name);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final on =
        ref.watch(transactionTagsProvider(widget.transactionId)).value ??
        const [];
    final onIds = {for (final t in on) t.id};
    final typed = cleanTagName(_input.text);
    final suggestions = [
      for (final u in [...?ref.watch(tagUsageProvider).value])
        if (!onIds.contains(u.tag.id) &&
            (typed == null || u.tag.name.contains(typed)))
          u.tag,
    ].take(8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Tags',
          style: theme.textTheme.bodyMedium!.copyWith(
            color: PesaColors.of(context).textMuted,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Tags group spending across categories, like #roadtrip.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (on.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in on)
                InputChip(
                  label: Text('#${tag.name}'),
                  onDeleted: () =>
                      untagTransaction(ref, widget.transactionId, tag.id),
                  deleteButtonTooltipMessage: 'Remove #${tag.name}',
                ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: _input,
          maxLength: 41,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            prefixText: '#',
            hintText: 'Add a tag',
            counterText: '',
            suffixIcon: typed == null
                ? null
                : IconButton(
                    tooltip: 'Add a tag',
                    icon: const Icon(Icons.add),
                    onPressed: () => _add(_input.text),
                  ),
          ),
          onSubmitted: _add,
        ),
        if (suggestions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final tag in suggestions)
                ActionChip(
                  label: Text('#${tag.name}'),
                  onPressed: () =>
                      tagTransaction(ref, widget.transactionId, tag.id),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Filters Activity to one tag, with All first: a drop-down once there are
/// two tags or more, else two chips. Shows nothing until a tag exists.
class TagFilterChips extends ConsumerWidget {
  const TagFilterChips({
    required this.selectedTagId,
    required this.onSelected,
    super.key,
  });

  final int? selectedTagId;
  final ValueChanged<int?> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tags = [
      for (final u in [...?ref.watch(tagUsageProvider).value])
        if (u.count > 0) u.tag,
    ];
    if (tags.isEmpty) return const SizedBox.shrink();
    if (tags.length > 1) {
      final known = tags.any((t) => t.id == selectedTagId);
      return ChoiceMenu<int?>(
        key: const Key('tag-filter'),
        name: 'Tag',
        options: [
          (null, 'All tags'),
          for (final tag in tags) (tag.id, '#${tag.name}'),
        ],
        value: known ? selectedTagId : null,
        highlight: known,
        itemKey: (id) => Key('tag-filter-${id ?? 'all'}'),
        onChanged: onSelected,
      );
    }
    final tag = tags.single;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          ChoiceChip(
            label: const Text('All tags'),
            selected: selectedTagId == null,
            onSelected: (_) => onSelected(null),
          ),
          const SizedBox(width: 8),
          ChoiceChip(
            label: Text('#${tag.name}'),
            selected: selectedTagId == tag.id,
            onSelected: (selected) => onSelected(selected ? tag.id : null),
          ),
        ],
      ),
    );
  }
}
