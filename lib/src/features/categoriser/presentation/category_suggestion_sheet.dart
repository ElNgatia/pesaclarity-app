import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart' hide Tag;
import '../../../data/repositories/categories_repository.dart';
import '../../../data/repositories/category_suggestions_repository.dart';
import '../../../domain/categoriser/suggester.dart';
import '../../../domain/categoriser/use_for_all.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/lending/loan_link.dart';
import '../../../domain/payees/payee_identifier.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/marks.dart';
import '../../../shared/widgets/sections.dart';
import '../../../theme/brand_tokens.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../../lending/application/lending_actions.dart';
import '../../lending/presentation/loan_from_transaction.dart';
import '../../payees/application/payee_merge.dart';
import '../../payees/presentation/category_picker.dart';
import '../../payees/presentation/same_person_sheet.dart';
import '../../spaces/application/spaces_providers.dart';
import '../application/categoriser_providers.dart';
import '../application/use_for_all.dart';

/// Short line on where a suggestion came from.
String suggestionSourceLabel(SuggestionSource source) => switch (source) {
  SuggestionSource.correction => 'Your earlier choice for this payee',
  SuggestionSource.model => 'Suggested on this phone',
  SuggestionSource.rules => 'Based on the payee and message type',
  SuggestionSource.similarPayee => 'Like a payee you sorted',
};

/// Why [suggestion] was made: for a similar payee, which one ("Like NAIVAS
/// KILIMANI"), and for a payee of the same name on another number that it
/// may be someone else; otherwise where it came from.
String suggestionReason(CategorySuggestion suggestion) =>
    switch (suggestion.like) {
      final like? when suggestion.otherNumber => sameNameOtherNumber(
        like,
        suggestion.likeNumber,
      ),
      final like? => 'Like $like',
      null => suggestionSourceLabel(suggestion.source),
    };

/// "Same name as JOHN KAMAU on 0700 ••• 001, but this is another number: it
/// may be someone else". The number is shown masked
/// ([PayeeIdentifier.shortLabel]), and left out when it is not known.
String sameNameOtherNumber(String name, PayeeIdentifier? number) =>
    'Same name as $name${number == null ? '' : ' on ${number.shortLabel}'}, '
    'but this is another number: it may be someone else';

/// Sets [entry]'s category to [categoryId], for that transaction only,
/// then offers to use it for all of the payee's transactions.
///
/// Accepted from a payee of the same name on another number ([suggestion]'s
/// [CategorySuggestion.otherNumber]), it first asks whether the two are one
/// person ([askSamePerson]), once the sheet it was taken on has closed: if
/// they are, they become one payee and take the category; if not, "Use for
/// all" is offered as before.
Future<void> confirmCategory(
  BuildContext context,
  LedgerEntry entry,
  int categoryId,
  CategorySuggestion? suggestion,
) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final navigator = Navigator.maybeOf(context);
  final route = ModalRoute.of(context);
  await container
      .read(categorySuggestionsRepositoryProvider)
      .confirm(
        entry,
        categoryId: categoryId,
        at: container.read(clockProvider)(),
        suggestion: suggestion,
      );
  final payee = entry.payeeName ?? entry.counterpartyName;
  final categories = container.read(categoryListProvider).value ?? const [];
  final category = categories.where((c) => c.id == categoryId).firstOrNull;
  final sameParty =
      entry.payeeId != null ||
      (entry.counterpartyKind != null && entry.counterpartyValue != null);
  void useForAll() {
    if (messenger == null || payee == null || category == null || !sameParty) {
      return;
    }
    offerUseForPayee(
      messenger,
      category: category.name,
      payee: payee,
      from: route,
      onUse: () =>
          container.read(useForAllProvider).forPayeeOf(entry, categoryId),
    );
  }

  final samePerson =
      suggestion == null ||
          suggestion.categoryId != categoryId ||
          navigator == null
      ? null
      : await container
            .read(payeeMergeActionsProvider)
            .afterSuggestion(entry, suggestion);
  if (samePerson == null) {
    useForAll();
    return;
  }
  // From the navigator, which outlives the sheet the category was taken on.
  _whenClosed(route, () {
    if (navigator!.mounted) {
      unawaited(
        askSamePerson(navigator.context, samePerson, otherwise: useForAll),
      );
    }
  });
}

/// Runs [then] once [from], a sheet, has closed, or now when [from] is a
/// screen or already closed.
void _whenClosed(Route<Object?>? from, VoidCallback then) {
  if (from is PopupRoute<Object?> && from.isActive) {
    unawaited(from.popped.then((_) => then()));
  } else {
    then();
  }
}

/// How long a note with a button stays before it goes on its own.
const _noteDuration = Duration(seconds: 6);

/// "Use Food for all Tamu Tamu transactions?": a note whose action runs
/// [onUse], then says how many changed and offers Undo. Nothing changes for
/// the payee's other transactions unless it is tapped. Asked from a sheet
/// ([from]), the note waits until the sheet closes, so it never covers the
/// sheet's buttons; it goes on its own after a few seconds, or when another
/// sheet opens or the tab changes.
void offerUseForPayee(
  ScaffoldMessengerState messenger, {
  required String category,
  required String payee,
  required Future<UseForAll> Function() onUse,
  Route<Object?>? from,
}) {
  if (payee.trim().isEmpty) return;
  void note(String text, [String? action, VoidCallback? onPressed]) {
    if (!messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // Never over a sheet's buttons: it goes when one opens.
          content: ClearOfSheets(child: Text(text)),
          duration: _noteDuration,
          persist: false,
          action: action == null || onPressed == null
              ? null
              : SnackBarAction(label: action, onPressed: onPressed),
        ),
      );
  }

  void offer() => note(
    'Use $category for all $payee transactions?',
    'Use for all',
    () async {
      final done = await onUse();
      note(
        _useForAllDone(done.changed, category: category, payee: payee),
        'Undo',
        () async {
          await done.undo();
          note('Put back as it was.');
        },
      );
    },
  );

  _whenClosed(from, offer);
}

/// What "Use for all" says it did.
String _useForAllDone(
  int changed, {
  required String category,
  required String payee,
}) => switch (changed) {
  0 => 'New $payee transactions will be $category.',
  1 => 'Changed 1 other $payee transaction to $category.',
  _ => 'Changed $changed other $payee transactions to $category.',
};

/// Opens the sheet to accept [suggestion] for [entry], or the category
/// picker to choose one, the same picker as everywhere else. With no
/// suggestion, the picker opens straight away. [onDetails], when given,
/// opens the transaction's full sheet from a Details link on this one.
Future<void> showCategorySuggestionSheet(
  BuildContext context, {
  required LedgerEntry entry,
  required String title,
  CategorySuggestion? suggestion,
  VoidCallback? onDetails,
}) async {
  if (suggestion == null) {
    final choice = await _pickFor(context, entry);
    if (!context.mounted) return;
    if (await _loanOf(context, entry, choice) case final link?) {
      if (context.mounted) {
        await linkToLoan(context, loanSubjectOf(entry), link);
      }
      return;
    }
    if (choice case ChosenCategory(:final id?)) {
      if (context.mounted) await confirmCategory(context, entry, id, null);
    }
    return;
  }
  await showAppSheet<void>(
    context: context,
    builder: (context) => CategorySuggestionSheet(
      entry: entry,
      title: title,
      suggestion: suggestion,
      onDetails: onDetails,
    ),
  );
}

/// What [entry] can be in Lent and borrowed in the open space.
List<LoanLink> _loanLinks(BuildContext context, LedgerEntry entry) =>
    loanLinksFor(
      ProviderScope.containerOf(
        context,
        listen: false,
      ).read(activeSpaceProvider).kind,
      loanSubjectOf(entry),
    );

/// The category picker for [entry]: income categories for money in,
/// spending ones for money out, and in a Personal-style space what it can
/// be in Lent and borrowed.
Future<CategoryChoice?> _pickFor(
  BuildContext context,
  LedgerEntry entry, {
  int? selectedId,
}) => pickCategory(
  context,
  selectedId: selectedId,
  allowType: (t) =>
      entry.isInflow ? t != CategoryType.expense : t != CategoryType.income,
  loanLinks: _loanLinks(context, entry),
);

/// The loan [choice] makes [entry]: one of Lent and borrowed's answers, or
/// Money lent picked from the list. Null for any other category.
Future<LoanLink?> _loanOf(
  BuildContext context,
  LedgerEntry entry,
  CategoryChoice? choice,
) async => switch (choice) {
  LoanChoice(:final link) => link,
  ChosenCategory(:final id?) => loanLinkOfCategory(
    ProviderScope.containerOf(
      context,
      listen: false,
    ).read(categoriesRepositoryProvider),
    _loanLinks(context, entry),
    loanSubjectOf(entry),
    id,
  ),
  _ => null,
};

/// Shows the suggested category with its confidence: one tap accepts it,
/// and Change opens the category picker.
class CategorySuggestionSheet extends ConsumerStatefulWidget {
  const CategorySuggestionSheet({
    required this.entry,
    required this.title,
    this.suggestion,
    this.onDetails,
    super.key,
  });

  final LedgerEntry entry;
  final String title;
  final CategorySuggestion? suggestion;

  /// Opens the transaction's full sheet, with its date, account, receipt
  /// and every way to sort it, once this one has closed. Shown as a Details
  /// link under the buttons when given.
  final VoidCallback? onDetails;

  @override
  ConsumerState<CategorySuggestionSheet> createState() =>
      _CategorySuggestionSheetState();
}

class _CategorySuggestionSheetState
    extends ConsumerState<CategorySuggestionSheet> {
  var _saving = false;

  Future<void> _save(int categoryId) async {
    if (_saving) return;
    setState(() => _saving = true);
    await confirmCategory(context, widget.entry, categoryId, widget.suggestion);
    if (mounted) Navigator.pop(context);
  }

  Future<void> _change(int? suggestedId) async {
    final choice = await _pickFor(
      context,
      widget.entry,
      selectedId: suggestedId,
    );
    if (!mounted) return;
    if (await _loanOf(context, widget.entry, choice) case final link?) {
      if (!mounted) return;
      await linkToLoan(context, loanSubjectOf(widget.entry), link);
      if (mounted) Navigator.pop(context);
      return;
    }
    if (choice case ChosenCategory(:final id?)) await _save(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final entry = widget.entry;
    final suggestion = widget.suggestion;
    final all = ref.watch(categoryListProvider).value ?? const <Category>[];
    final byId = {for (final c in all) c.id: c};
    final suggested = suggestion == null ? null : byId[suggestion.categoryId];
    return SheetBody(
      title: widget.title,
      subtitle: shownMoney(context, entry.signedMinor),
      children: [
        if (suggestion != null && suggested != null) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.brandSoft,
              borderRadius: BorderRadius.circular(BrandTokens.cardRadius),
            ),
            child: Padding(
              padding: const EdgeInsets.all(Layout.cardPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionLabel(
                    'Suggested category',
                    padding: EdgeInsets.only(bottom: 6),
                  ),
                  Text(suggested.name, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    '${suggestion.percent}% sure · '
                    '${suggestionReason(suggestion)}',
                    style: theme.textTheme.bodyMedium!.copyWith(
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          ButtonPair(
            primary: FilledButton(
              key: const Key('category-accept'),
              onPressed: _saving ? null : () => _save(suggested.id),
              child: const Text('Accept'),
            ),
            secondary: OutlinedButton(
              key: const Key('category-change'),
              onPressed: _saving ? null : () => _change(suggested.id),
              child: const Text('Change'),
            ),
          ),
        ],
        if (widget.onDetails case final details?)
          DetailsLink(
            key: const Key('category-details'),
            open: details,
            enabled: !_saving,
          ),
      ],
    );
  }
}
