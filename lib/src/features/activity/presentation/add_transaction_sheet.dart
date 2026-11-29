import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/app_database.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/adaptive/adaptive.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/choice_menu.dart';
import '../../../shared/widgets/form_fields.dart';
import '../../../theme/pesa_colors.dart';
import '../../currency/application/currency_controller.dart';
import '../../payees/presentation/category_picker.dart';
import '../../sharing/application/share_providers.dart';
import '../application/activity_providers.dart';
import '../application/transaction_edit.dart';

/// Opens the sheet for adding a transaction by hand.
Future<void> showAddTransactionSheet(BuildContext context) =>
    showAppSheet<void>(
      context: context,
      builder: (context) => const AddTransactionSheet(),
    );

/// Opens the add form filled in with [record], a transaction typed in by
/// hand, to save changes over it (decision 0036).
Future<void> showEditTransactionSheet(
  BuildContext context,
  TransactionRecord record,
) => showAppSheet<void>(
  context: context,
  builder: (context) => AddTransactionSheet(editing: record),
);

/// Name of the account made for hand-added money when there is none yet.
const cashAccountName = 'Cash';

/// A form for cash spending, or anything the messages missed. Given
/// [editing], it is that transaction's Edit: filled in with it, saving
/// over it.
class AddTransactionSheet extends ConsumerStatefulWidget {
  const AddTransactionSheet({this.editing, super.key});

  /// The transaction typed in by hand that this form edits.
  final TransactionRecord? editing;

  @override
  ConsumerState<AddTransactionSheet> createState() =>
      _AddTransactionSheetState();
}

class _AddTransactionSheetState extends ConsumerState<AddTransactionSheet> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _name = TextEditingController();
  var _direction = TransactionDirection.outflow;
  int? _accountId;
  int? _categoryId;
  CalendarDate? _date;

  /// In a shared space, who it is for when typed in for someone else.
  String? _addedBy;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.editing case final r?) {
      _amount.text = formatMoney(
        Money(r.amountMinor, currency: r.currency),
        withCurrency: false,
      );
      _name.text = r.counterpartyName ?? '';
      _direction = r.direction;
      _accountId = r.accountId;
      _categoryId = r.categoryOverrideId;
      _date = CalendarDate.local(r.occurredAt);
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
    super.dispose();
  }

  /// The currency of the account the money is in: the base currency for
  /// the cash account made when there is none.
  String _currency(Map<int, Account> accounts) {
    final id = _accountId ?? accounts.keys.firstOrNull;
    return accounts[id]?.currency ?? ref.read(baseCurrencyProvider);
  }

  Future<void> _save(CalendarDate today, Map<int, Account> accounts) async {
    if (!_form.currentState!.validate()) return;
    final currency = _currency(accounts);
    // The field has checked it reads in the account's currency.
    final amount = parseMoneyMinor(_amount.text, currency: currency)!;
    setState(() => _saving = true);

    final now = ref.read(clockProvider)();
    final date = _date ?? today;
    if (widget.editing case final r?) {
      final name = _name.text.trim();
      await ref
          .read(transactionEditorProvider)
          .edit(
            r.id,
            TransactionChanges(
              accountId: _accountId ?? r.accountId,
              // The same day keeps its time; another is placed at noon, as
              // when it is added.
              occurredAt: date == CalendarDate.local(r.occurredAt)
                  ? r.occurredAt
                  : date.startInstant.add(const Duration(hours: 12)),
              amountMinor: amount,
              currency: currency,
              direction: _direction,
              counterpartyName: name.isEmpty ? null : name,
              categoryId: _categoryId,
            ),
          );
      if (mounted) Navigator.pop(context);
      return;
    }
    var accountId = _accountId ?? accounts.keys.firstOrNull;
    accountId ??= await ref
        .read(accountsRepositoryProvider)
        .add(
          AccountsCompanion.insert(
            name: cashAccountName,
            type: AccountType.cash,
            currency: Value(currency),
            openingDate: today.startInstant,
          ),
        );
    final name = _name.text.trim();
    final id = await ref
        .read(transactionsRepositoryProvider)
        .add(
          TransactionsCompanion.insert(
            accountId: accountId,
            // A past day is placed at noon so it lands on that Nairobi day.
            occurredAt: date == today
                ? now
                : date.startInstant.add(const Duration(hours: 12)),
            amountMinor: amount,
            // The account's currency: an M-Pesa payment is in KES whatever
            // the base currency.
            currency: Value(currency),
            direction: _direction,
            source: TransactionSource.manual,
            counterpartyName: Value(name.isEmpty ? null : name),
            categoryOverrideId: Value(_categoryId),
          ),
        );
    if (_addedBy case final by?) {
      await ref.read(shareRepositoryProvider)?.addedFor(id, by);
    }
    if (mounted) Navigator.pop(context);
  }

  /// How far back the date goes: two years, or the day of the transaction
  /// being edited when that is older.
  CalendarDate _firstDate(CalendarDate today) {
    final twoYears = CalendarDate(today.year - 2, 1, 1);
    final at = widget.editing?.occurredAt;
    if (at == null) return twoYears;
    final day = CalendarDate.local(at);
    return day.isBefore(twoYears) ? day : twoYears;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final accounts = ref.watch(activityAccountsProvider).value ?? const {};
    final date = _date ?? today;
    final base = ref.watch(baseCurrencyProvider);
    final shared = ref.watch(shareOverviewProvider).value;
    // Who it was for is said once, when it is added.
    final share = shared != null && shared.shared && widget.editing == null
        ? shared
        : null;
    final currency = _currency(accounts);
    final typed = parseMoneyMinor(_amount.text, currency: currency);
    final inBase = typed == null || currency == base
        ? null
        : ref
              .watch(currencyConverterProvider)
              .convert(typed, currency, ref.read(clockProvider)());
    // Accounts in more than one currency show theirs.
    final mixed = accounts.values.map((a) => a.currency).toSet().length > 1;
    String accountLabel(Account a) =>
        mixed ? '${a.name} · ${a.currency}' : a.name;

    final muted = theme.textTheme.bodyMedium!.copyWith(
      color: PesaColors.of(context).textMuted,
    );

    return Form(
      key: _form,
      child: SheetBody(
        title: widget.editing == null
            ? 'Add a transaction'
            : 'Edit transaction',
        children: [
          AdaptiveSegmented<TransactionDirection>(
            segments: const [
              (TransactionDirection.outflow, 'Money out'),
              (TransactionDirection.inflow, 'Money in'),
            ],
            selected: _direction,
            onChanged: (value) => setState(() {
              _direction = value;
              _categoryId = null;
            }),
          ),
          const SizedBox(height: 16),
          AmountField(
            key: const Key('add-transaction-amount'),
            controller: _amount,
            label: 'Amount',
            currency: currency,
            autofocus: widget.editing == null,
            onChanged: (_) => setState(() {}),
          ),
          if (inBase != null) ...[
            const SizedBox(height: 4),
            Text(
              '≈ ${formatMoney(Money(inBase.baseMinor, currency: base))} '
              "at today's rate",
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 12),
          LabeledField(
            label: _direction == TransactionDirection.outflow
                ? 'Paid to'
                : 'Received from',
            child: TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
            ),
          ),
          const SizedBox(height: 12),
          CategorySelectorField(
            key: const Key('add-transaction-category'),
            selectedId: _categoryId,
            allowType: (type) => _direction == TransactionDirection.inflow
                ? type != CategoryType.expense
                : type != CategoryType.income,
            onChanged: (id) => setState(() => _categoryId = id),
          ),
          if (accounts.length > 1) ...[
            const SizedBox(height: 12),
            Text('Account', style: muted),
            const SizedBox(height: 4),
            ChoiceMenu<int>(
              key: const Key('add-transaction-account'),
              name: 'Account',
              expand: true,
              options: [
                for (final a in accounts.values) (a.id, accountLabel(a)),
              ],
              value: _accountId ?? accounts.keys.first,
              onChanged: (id) => setState(() => _accountId = id),
            ),
          ],
          if (share != null && share.others.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Added by', style: muted),
            const SizedBox(height: 4),
            ChoiceMenu<String>(
              key: const Key('add-transaction-added-by'),
              name: 'Added by',
              expand: true,
              options: [
                (share.myId!, 'You'),
                for (final m in share.others)
                  if (m.role.canSend) (m.id, m.name),
              ],
              value: _addedBy ?? share.myId!,
              onChanged: (id) =>
                  setState(() => _addedBy = id == share.myId ? null : id),
            ),
          ],
          const SizedBox(height: 12),
          DateField(
            key: const Key('add-transaction-date'),
            label: 'Date',
            value: date,
            firstDate: _firstDate(today),
            lastDate: today,
            onChanged: (picked) => setState(() => _date = picked),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : () => _save(today, accounts),
            child: Text(widget.editing == null ? 'Save' : 'Save changes'),
          ),
        ],
      ),
    );
  }
}
