import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/lending/loan_link.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/states.dart';
import '../../../theme/pesa_colors.dart';
import '../../lending/application/lending_providers.dart';
import '../application/transaction_edit.dart';

/// What the transaction sheet says about changing a transaction itself
/// (decision 0036).
abstract final class TransactionEditText {
  static const edit = 'Edit';
  static const delete = 'Delete';

  /// In the sheet's top line, for one typed in by hand.
  static const addedByHand = 'Added by hand';

  static String deleteTitle(String name) => 'Delete $name?';

  /// "500 from Cash on 19 Nov. It leaves your totals and Cash's balance."
  static String deleteBody({
    required String money,
    required String account,
    required bool outflow,
    required String day,
    String? loan,
  }) => [
    '$money ${outflow ? 'from' : 'into'} $account on $day.',
    "It leaves your totals and $account's balance.",
    ?loan,
  ].join(' ');

  /// What deleting does to the loan it is linked to.
  static String loanGoes(LoanLink link, String person, String money) =>
      switch (link) {
        LoanLink.lent => 'The loan to $person goes with it.',
        LoanLink.borrowed => 'The loan from $person goes with it.',
        LoanLink.repaidLent => 'What $person owes you goes back up by $money.',
        LoanLink.repaidBorrowed =>
          'What you owe $person goes back up by $money.',
      };

  static String deleted(String name) => 'Deleted $name.';
  static const undo = 'Undo';
  static const notBack = 'It could not come back: its account is gone.';

  /// Under the amount of one a message or a statement says.
  static String fromSource(String account, {required bool statement}) {
    final what = statement ? 'statement' : 'message';
    return "From $account's $what, so its amount and date stay as the "
        '$what says.';
  }

  /// Under the amount of a business's sale or record.
  static const throughItsRecord =
      'It changes through its sale or record, not here.';
}

/// How long the note after Delete offers Undo (decision 0036).
const undoNoteDuration = Duration(seconds: 10);

/// Under a transaction's amount on its sheet: what can be done to the
/// transaction itself (decision 0036). One typed in by hand has Edit and
/// Delete; one a message or a statement says keeps its amount and date,
/// and says so; a business's sale or record changes through it. Nothing
/// for the rest, whose sheet has its own way back (Undo this correction,
/// switching back, the savings account's page).
class TransactionActions extends ConsumerWidget {
  const TransactionActions({
    required this.id,
    required this.name,
    required this.accountName,
    required this.amountMinor,
    required this.currency,
    required this.occurredAt,
    required this.outflow,
    required this.onEdit,
    super.key,
  });

  final int id;

  /// What the sheet calls it: its payee, or the name typed.
  final String name;
  final String accountName;
  final int amountMinor;
  final String currency;
  final DateTime occurredAt;
  final bool outflow;

  /// Opens the edit form.
  final VoidCallback onEdit;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final money = shownMoney(context, amountMinor, currency: currency);
    final loan = ref.read(loanLinksProvider).value?[id];
    final yes = await confirmDelete(
      context,
      title: TransactionEditText.deleteTitle(name),
      body: TransactionEditText.deleteBody(
        money: money,
        account: accountName,
        outflow: outflow,
        day: shortDate(CalendarDate.local(occurredAt)),
        loan: loan == null
            ? null
            : TransactionEditText.loanGoes(loan.link, loan.person, money),
      ),
    );
    if (!yes || !context.mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final undo = await ref.read(transactionEditorProvider).delete(id);
    // The sheet closes with it, so the note goes to the screen below.
    navigator.pop();
    if (undo == null) return;
    showNoteOn(
      messenger,
      TransactionEditText.deleted(name),
      action: TransactionEditText.undo,
      actionFor: undoNoteDuration,
      onAction: () => unawaited(
        undo().then((back) {
          if (back || !navigator.mounted) return;
          showNote(
            navigator.context,
            TransactionEditText.notBack,
            problem: true,
          );
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final origin = ref.watch(rowOriginProvider(id)).value;
    final theme = Theme.of(context);
    final note = theme.textTheme.bodySmall!.copyWith(
      color: PesaColors.of(context).textMuted,
    );
    Widget says(String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(text, key: const Key('transaction-source-note'), style: note),
    );
    return switch (origin) {
      RowOrigin.byHand => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('transaction-edit'),
                icon: const Icon(Icons.edit_outlined),
                label: const Text(TransactionEditText.edit),
                onPressed: onEdit,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('transaction-delete'),
                icon: const Icon(Icons.delete_outline),
                label: const Text(TransactionEditText.delete),
                onPressed: () => _delete(context, ref),
              ),
            ),
          ],
        ),
      ),
      RowOrigin.message => says(
        TransactionEditText.fromSource(accountName, statement: false),
      ),
      RowOrigin.statement => says(
        TransactionEditText.fromSource(accountName, statement: true),
      ),
      RowOrigin.business => says(TransactionEditText.throughItsRecord),
      _ => const SizedBox.shrink(),
    };
  }
}
