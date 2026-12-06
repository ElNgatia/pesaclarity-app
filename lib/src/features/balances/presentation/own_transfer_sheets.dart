import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/money/balance_visibility.dart';
import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/enums.dart';
import '../../../domain/ledger/activity_lines.dart';
import '../../../domain/ledger/cross_currency_transfers.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/own_move_question.dart';
import '../../../domain/savings/savings_account.dart';
import '../../../domain/time/calendar.dart';
import '../../../shared/format/date_labels.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/app_sheet.dart';
import '../../../shared/widgets/figures.dart';
import '../../../shared/widgets/marks.dart';
import '../../../theme/pesa_colors.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../../currency/application/currency_controller.dart';
import '../../savings/application/savings_providers.dart';
import '../../savings/presentation/savings_account_screen.dart';
import '../application/balance_actions.dart';
import '../application/balances_providers.dart';
import 'balance_text.dart';
import 'balances_screen.dart';

/// "KCB → M-Pesa", for an own transfer's line, with the accounts' [names]
/// by id.
String transferTitle(OwnTransferLine line, Map<int, String> names) {
  String name(int? id) => names[id] ?? 'Account';
  final out = line.outflow;
  final into = line.inflow;
  if (out != null && into != null) {
    return '${name(out.accountId)} → ${name(into.accountId)}';
  }
  final shown = line.shown;
  final other = shown.transferAccountId;
  if (other != null) {
    return shown.isOutflow
        ? '${name(shown.accountId)} → ${name(other)}'
        : '${name(other)} → ${name(shown.accountId)}';
  }
  return out != null
      ? 'From ${name(out.accountId)}'
      : 'To ${name(into!.accountId)}';
}

/// "Own transfer · not spending · fee 30", or what it waits for.
String transferSubtitle(
  BuildContext context,
  OwnTransferLine line,
  Map<int, String> names,
) {
  final shown = line.shown;
  final other = shown.transferAccountId;
  if (shown.transferPairId == null && other != null) {
    return BalanceText.waitingFor(names[other] ?? 'Account');
  }
  final fee = line.outflow?.feeMinor ?? 0;
  return [
    BalanceText.ownTransfer,
    BalanceText.notSpending,
    if (fee > 0) BalanceText.feeOf(shownMoney(context, fee)),
  ].join(' · ');
}

/// An own transfer's line under its title: what [transferSubtitle] says,
/// or, for a move guessed from the amount and time alone, the question
/// "Was this a move between your accounts?" (decision 0030), drawn as
/// Activity asks to name a payee.
class OwnTransferSubtitle extends ConsumerWidget {
  const OwnTransferSubtitle(
    this.line,
    this.names, {
    required this.style,
    super.key,
  });

  final OwnTransferLine line;

  /// The accounts' names by id.
  final Map<int, String> names;
  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asked = ref.watch(ownMoveQuestionsProvider).value ?? const {};
    if (asked.containsKey(line.shown.id)) {
      return Text(
        BalanceText.moveQuestion,
        key: Key('own-move-question-${line.shown.id}'),
        style: style.copyWith(color: PesaColors.of(context).warning),
      );
    }
    return Text(
      transferSubtitle(context, line, names),
      style: style,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// A matched own transfer: both sides, and Unmatch.
Future<void> showOwnTransferSheet(BuildContext context, OwnTransferLine line) =>
    showAppSheet<void>(
      context: context,
      builder: (context) => AmountsHiddenScope(child: _OwnTransferSheet(line)),
    );

/// `1 USD = 130.50 KES`: what one [from] bought ([fromBuys] of [to]),
/// written the way round that reads as more than one.
String exchangeRateLabel(String from, String to, double fromBuys) =>
    fromBuys >= 1
    ? '1 $from = ${_rate(fromBuys)} $to'
    : '1 $to = ${_rate(1 / fromBuys)} $from';

/// `130.50`, `3,600.00`.
String _rate(double rate) {
  final hundredths = (rate * 100).round();
  final major = (hundredths ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+$)'),
    (_) => ',',
  );
  return '$major.${(hundredths % 100).toString().padLeft(2, '0')}';
}

/// [minor] of [currency] with its code and every minor unit, such as
/// `USD 100.00`, or dots while amounts are hidden.
String exactMoney(BuildContext context, int minor, String currency) =>
    AmountsHidden.of(context)
    ? '$currency $maskedDigits'
    : formatMoney(Money(minor, currency: currency), alwaysShowMinorUnits: true);

/// The amount [entry] moved, in the currency it moved in.
String _ownAmount(BuildContext context, LedgerEntry entry) => exactMoney(
  context,
  entry.originalAmountMinor ?? entry.amountMinor,
  entry.originalCurrency ?? entry.currency,
);

class _OwnTransferSheet extends ConsumerWidget {
  const _OwnTransferSheet(this.line);

  final OwnTransferLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountInfosProvider).value ?? const {};
    final names = {
      for (final MapEntry(:key, :value) in accounts.entries) key: value.name,
    };
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final shown = line.shown;
    final savings = ref.watch(savingsEntryProvider(shown.id)).value;
    final question =
        (ref.watch(ownMoveQuestionsProvider).value ?? const {})[shown.id];
    String when(DateTime at) =>
        '${dayHeading(CalendarDate.local(at), today: today)} ${formatTime(at)}';
    final out = line.outflow;
    final into = line.inflow;
    // Both sides, in two currencies: each in its own, with the rates.
    final across =
        out != null && into != null && isCrossCurrencyPair(out, into);
    return SheetBody(
      title: transferTitle(line, names),
      subtitle: question != null
          ? BalanceText.moveQuestion
          : transferSubtitle(context, line, names),
      children: [
        Card(
          child: Column(
            children: [
              if (out != null)
                LabelValueRow(
                  label: 'Out of ${accounts[out.accountId]?.name ?? ''}',
                  detail: when(out.occurredAt),
                  value: across
                      ? _ownAmount(context, out)
                      : shownMoney(context, out.amountMinor),
                ),
              if (into != null)
                LabelValueRow(
                  label: 'Into ${accounts[into.accountId]?.name ?? ''}',
                  detail: when(into.occurredAt),
                  value: across
                      ? _ownAmount(context, into)
                      : shownMoney(context, into.amountMinor),
                ),
              if (across) ..._exchangeRows(context, ref, out, into),
            ],
          ),
        ),
        // Money into or out of a savings app, such as Chumz, is not
        // unmatched one payment at a time: its page can remove the app.
        if (savings != null)
          ..._savingsPart(context, savings, accounts)
        else if (question != null)
          ..._questionPart(context, ref, question)
        else ...[
          const SizedBox(height: 8),
          Text(
            BalanceText.unmatchNote,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          _unmatchButton(context, ref, shown),
        ],
      ],
    );
  }

  /// Yes and No for a move guessed from the amount and time alone, laid
  /// out as the unmatch part is.
  List<Widget> _questionPart(
    BuildContext context,
    WidgetRef ref,
    OwnMoveQuestion question,
  ) {
    Future<void> answer({required bool yes}) async {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      await answerOwnMove(ref, question, yes: yes);
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(yes ? BalanceText.moveKept : BalanceText.moveApart),
        ),
      );
    }

    return [
      const SizedBox(height: 8),
      Text(
        BalanceText.moveNote(question.senderName),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 16),
      FilledButton(
        key: const Key('own-move-yes'),
        onPressed: () => answer(yes: true),
        child: const Text(BalanceText.moveYes),
      ),
      const SizedBox(height: 8),
      OutlinedButton(
        key: const Key('own-move-no'),
        onPressed: () => answer(yes: false),
        child: const Text(BalanceText.moveNo),
      ),
    ];
  }

  List<Widget> _savingsPart(
    BuildContext context,
    SavingsEntryLink savings,
    Map<int, AccountInfo> accounts,
  ) {
    final name = accounts[savings.accountId]?.name ?? 'Savings';
    return [
      const SizedBox(height: 8),
      Text(
        BalanceText.savingsNote(name),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 16),
      OutlinedButton(
        key: const Key('own-transfer-savings'),
        onPressed: () {
          final navigator = Navigator.of(context);
          navigator.pop();
          unawaited(showSavingsAccount(navigator.context, savings.accountId));
        },
        child: Text(BalanceText.openSavings(name)),
      ),
    ];
  }

  Widget _unmatchButton(
    BuildContext context,
    WidgetRef ref,
    LedgerEntry shown,
  ) => OutlinedButton(
    key: const Key('own-transfer-unmatch'),
    onPressed: () async {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      await unmatchOwnTransfer(ref, shown);
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text(BalanceText.unmatched)),
      );
    },
    child: const Text(BalanceText.unmatch),
  );
}

/// The rate the person got, the day's rate when the money arrived and what
/// the exchange cost, for the own transfer across currencies [out] and
/// [into].
List<Widget> _exchangeRows(
  BuildContext context,
  WidgetRef ref,
  LedgerEntry out,
  LedgerEntry into,
) {
  final outIn = out.originalCurrency ?? out.currency;
  final inIn = into.originalCurrency ?? into.currency;
  final day = CalendarDate.local(into.occurredAt);
  final quote = dayRatesOf(ref.watch(currencyConverterProvider))(
    outIn,
    inIn,
    into.occurredAt,
  );
  // Changed into the base: read as an invoice paid in [out]'s currency
  // is (see [conversionBreakdown]): the reference value, the rate gap, the
  // fees.
  final b = into.originalCurrency != null
      ? null
      : conversionBreakdown(
          out,
          into,
          dayRatesOf(ref.watch(currencyConverterProvider)),
        );
  final cost = into.exchangeCostMinor;
  final worth = b == null ? null : b.receivedMinor + b.lostToRateMinor;
  final share = cost == null
      ? null
      : worth == null
      ? exchangeCostBasisPoints(out, into)
      : worth <= 0
      ? null
      : (cost * 10000 / worth).round();
  String percent(int basisPoints) =>
      '${(basisPoints.abs() / 100).toStringAsFixed(1)}%';
  return [
    LabelValueRow(
      label: BalanceText.rateYouGot,
      detail: BalanceText.fromTheTwoAmounts,
      value: exchangeRateLabel(outIn, inIn, rateGotOf(out, into)),
    ),
    LabelValueRow(
      label: BalanceText.daysRate,
      detail: quote == null
          ? BalanceText.noRateThatDay
          : quote.approximate
          ? BalanceText.approximateRate
          : BalanceText.rateOf(shortDate(day)),
      value: quote == null
          ? BalanceText.notKnown
          : exchangeRateLabel(outIn, inIn, quote.rate),
    ),
    LabelValueRow(
      label: BalanceText.exchangeCost,
      detail: share == null
          ? BalanceText.costNotKnown
          : share >= 0
          ? BalanceText.overTheDaysRate(percent(share))
          : BalanceText.betterThanTheDaysRate(percent(share)),
      value: cost == null
          ? BalanceText.notKnown
          : exactMoney(context, cost, into.currency),
    ),
    if (b != null) ...[
      LabelValueRow(
        key: const Key('own-transfer-worth'),
        label: BalanceText.worthAtDaysRate,
        detail: BalanceText.whatWasChanged,
        value: exactMoney(context, worth!, b.receivedCurrency),
      ),
      if (b.lostToFeesMinor > 0)
        LabelValueRow(
          key: const Key('own-transfer-fees'),
          label: BalanceText.lostToFees,
          value: exactMoney(context, b.lostToFeesMinor, b.receivedCurrency),
        ),
      if (b.bankCostsMinor > 0)
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Notice(
            BalanceText.bankCharge,
            key: Key('own-transfer-bank-charge'),
          ),
        ),
    ],
  ];
}

/// On a transaction's sheet: for money in or out not yet matched, "Was
/// this your own money?" with the likely other side, or choosing the other
/// account so its side can come later. For a balance correction, Undo.
class OwnMoneySection extends ConsumerWidget {
  const OwnMoneySection(this.record, {super.key});

  final LedgerEntry record;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    // Entries on a savings app, such as Chumz interest, belong to its page.
    final savings = ref.watch(savingsEntryProvider(record.id)).value;
    if (savings != null) {
      final accounts = ref.watch(accountInfosProvider).value ?? const {};
      final name = accounts[savings.accountId]?.name ?? 'Savings';
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: OutlinedButton(
          key: const Key('transaction-savings'),
          onPressed: () {
            final navigator = Navigator.of(context);
            navigator.pop();
            unawaited(showSavingsAccount(navigator.context, savings.accountId));
          },
          child: Text(BalanceText.openSavings(name)),
        ),
      );
    }
    if (record.kind == TransactionKind.correction) {
      return Padding(
        padding: const EdgeInsets.only(top: 12),
        child: OutlinedButton(
          key: const Key('transaction-undo-correction'),
          onPressed: () async {
            final navigator = Navigator.of(context);
            await undoCorrection(ref, record.id);
            navigator.pop();
          },
          child: const Text('Undo this correction'),
        ),
      );
    }
    if (record.transferPairId != null || record.transferAccountId != null) {
      return const SizedBox.shrink();
    }
    final accounts = ref.watch(accountInfosProvider).value ?? const {};
    final others = [
      for (final a in accounts.values)
        if (a.id != record.accountId) a,
    ];
    if (others.isEmpty) return const SizedBox.shrink();
    final suggestions =
        ref
            .watch(
              transferSuggestionsProvider((
                id: record.id,
                at: record.occurredAt,
              )),
            )
            .value ??
        const [];
    final across =
        ref
            .watch(
              crossCurrencySuggestionsProvider((
                id: record.id,
                at: record.occurredAt,
              )),
            )
            .value ??
        const [];
    final isIn = record.direction == TransactionDirection.inflow;
    final today = CalendarDate.local(ref.watch(clockProvider)());

    Future<void> match(int partnerId) async {
      final navigator = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      await matchOwnTransfer(
        ref,
        isIn ? partnerId : record.id,
        isIn ? record.id : partnerId,
      );
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text(BalanceText.matched)),
      );
    }

    Future<void> chooseAccount() async {
      final chosen = await showAppSheet<int>(
        context: context,
        builder: (context) => SheetBody(
          title: isIn ? BalanceText.fromAnother : BalanceText.toAnother,
          children: [
            for (final a in others)
              ListTile(
                key: Key('own-account-${a.id}'),
                contentPadding: EdgeInsets.zero,
                leading: AccountLetter(a.name),
                title: Text(a.name),
                onTap: () => Navigator.pop(context, a.id),
              ),
          ],
        ),
      );
      if (chosen == null || !context.mounted) return;
      final navigator = Navigator.of(context);
      await setTransferAccount(ref, record.id, chosen);
      navigator.pop();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            BalanceText.ownMoney.toUpperCase(),
            style: theme.textTheme.labelMedium!.copyWith(
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Card(
            child: Column(
              children: [
                for (final s in suggestions)
                  ListTile(
                    key: Key('own-suggestion-${s.partner.id}'),
                    leading: AccountLetter(
                      accounts[s.partner.accountId]?.name ?? '#',
                    ),
                    title: Text(
                      '${accounts[s.partner.accountId]?.name ?? 'Account'}, '
                      '${shownMoney(context, s.partner.amountMinor, withCurrency: true)} '
                      '${s.partner.isOutflow ? 'out' : 'in'}',
                    ),
                    subtitle: Text(
                      [
                        '${dayHeading(s.partner.date, today: today)} '
                            '${formatTime(s.partner.occurredAt)}',
                        if (s.feeMinor(record.amountMinor) > 0)
                          BalanceText.plusFee(
                            shownMoney(
                              context,
                              isIn ? record.amountMinor : s.partner.amountMinor,
                            ),
                            shownMoney(context, s.feeMinor(record.amountMinor)),
                          ),
                      ].join(' · '),
                    ),
                    trailing: TextButton(
                      key: Key('own-match-${s.partner.id}'),
                      onPressed: () => match(s.partner.id),
                      child: const Text(BalanceText.match),
                    ),
                  ),
                // In another currency: in its own amount, with the rate the
                // two give.
                for (final t in across)
                  if (isIn ? t.outflow : t.inflow case final partner)
                    ListTile(
                      key: Key('own-suggestion-${partner.id}'),
                      leading: AccountLetter(
                        accounts[partner.accountId]?.name ?? '#',
                      ),
                      title: Text(
                        '${accounts[partner.accountId]?.name ?? 'Account'}, '
                        '${_ownAmount(context, partner)} '
                        '${partner.isOutflow ? 'out' : 'in'}',
                      ),
                      subtitle: Text(
                        [
                          '${dayHeading(partner.date, today: today)} '
                              '${formatTime(partner.occurredAt)}',
                          exchangeRateLabel(
                            t.outCurrency,
                            t.inCurrency,
                            t.rateGot,
                          ),
                          if (t.dayRate == null) BalanceText.noRateThatDay,
                        ].join(' · '),
                      ),
                      trailing: TextButton(
                        key: Key('own-match-${partner.id}'),
                        onPressed: () => match(partner.id),
                        child: const Text(BalanceText.match),
                      ),
                    ),
                ListTile(
                  key: const Key('own-choose-account'),
                  leading: const IconBadge(Icons.add),
                  title: Text(
                    isIn ? BalanceText.fromAnother : BalanceText.toAnother,
                  ),
                  subtitle: const Text(BalanceText.itsSideLater),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: chooseAccount,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
