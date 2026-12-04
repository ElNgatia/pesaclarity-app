import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/contracts_repository.dart';
import '../../../data/repositories/hours_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/accounts/bank_details.dart';
import '../../../domain/documents/invoice.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/time/calendar.dart';
import '../../documents/application/document_providers.dart';
import '../../invoices/application/invoice_providers.dart';
import '../../spaces/application/spaces_providers.dart';

/// Every contract in the open space, oldest first.
final contractsProvider = FutureProvider<List<Contract>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(contractsRepositoryProvider).all();
});

/// The hours logged in a month, by day then as logged.
final monthHoursProvider = FutureProvider.family<List<HourEntry>, YearMonth>((
  ref,
  month,
) {
  ref.watch(ledgerChangesProvider);
  return ref
      .watch(hoursRepositoryProvider)
      .between(month.firstDay, month.next.firstDay);
});

/// A contract's month: its hours by day and project, and what they bill.
class ContractMonth {
  ContractMonth(this.contract, this.month, Iterable<HourEntry> entries)
    : entries = [
        for (final e in entries)
          if (month.contains(e.day) &&
              contract.projects.any((p) => p.id != null && p.id == e.projectId))
            e,
      ];

  final Contract contract;
  final YearMonth month;
  final List<HourEntry> entries;

  /// The entries on [day] for [project].
  List<HourEntry> cell(CalendarDate day, int project) => [
    for (final e in entries)
      if (e.day == day && e.projectId == project) e,
  ];

  int minutesOn(CalendarDate day, {int? project}) => entries
      .where((e) => e.day == day && (project == null || e.projectId == project))
      .fold(0, (sum, e) => sum + e.minutes);

  /// Each day's minutes, for the days with any.
  Map<CalendarDate, int> get byDay {
    final out = <CalendarDate, int>{};
    for (final e in entries) {
      out[e.day] = (out[e.day] ?? 0) + e.minutes;
    }
    return out;
  }

  /// What is not invoiced yet in [currency], the contract's by default.
  ContractBill toBillIn([String? currency]) => billContract(contract, [
    for (final e in entries)
      if (e.invoiceId == null) e,
  ], currency: currency);

  /// What is not invoiced yet in the contract's currency.
  ContractBill get toBill => toBillIn();

  /// The currencies with hours to invoice, the contract's first: an
  /// invoice is in one currency, so each gets its own.
  List<String> get currenciesToBill => [
    for (final c in contractCurrencies(contract))
      if (toBillIn(c).lines.isNotEmpty) c,
  ];

  /// The days billed this month so far, invoiced or not, in every
  /// currency.
  int get billedMinutes => contractCurrencies(contract).fold(
    0,
    (sum, c) =>
        sum + billContract(contract, entries, currency: c).billedMinutes,
  );

  /// Whether every entry is on an invoice.
  bool get invoiced =>
      entries.isNotEmpty && entries.every((e) => e.invoiceId != null);

  /// The project last logged on, else the first.
  ContractProject? get lastProject {
    final latest = entries.isEmpty
        ? null
        : entries.reduce((a, b) => a.id > b.id ? a : b);
    return contract.projects
            .where((p) => p.id != null && p.id == latest?.projectId)
            .firstOrNull ??
        contract.projects.where((p) => p.id != null).firstOrNull;
  }
}

/// [contract]'s month of hours.
final contractMonthProvider =
    FutureProvider.family<ContractMonth?, ({int contract, YearMonth month})>((
      ref,
      key,
    ) async {
      final contracts = await ref.watch(contractsProvider.future);
      final c = contracts.where((c) => c.id == key.contract).firstOrNull;
      if (c == null) return null;
      return ContractMonth(
        c,
        key.month,
        await ref.watch(monthHoursProvider(key.month).future),
      );
    });

/// How [account] is printed on an invoice in full, with its [bank]
/// details a line each below.
String payToText(AccountInfo account, {BankDetails? bank}) => [
  [
    account.name,
    '${account.currency} account',
    if (account.reference case final r?) 'A/c $r',
  ].join(' · '),
  ...?bank?.lines,
].join('\n');

const _bankKey = 'accounts.bankDetails';

/// The bank details kept for each account, by its id.
final bankDetailsProvider = FutureProvider<Map<int, BankDetails>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final json = await ref
      .watch(appSettingsRepositoryProvider)
      .readJson(_bankKey);
  return {
    for (final MapEntry(:key, :value) in (json ?? const {}).entries)
      ?int.tryParse(key): BankDetails.fromJson(value),
  };
});

/// The same, with the number masked, for the screen.
String payToMasked(AccountInfo account) => [
  account.name,
  '${account.currency} account',
  if (account.reference case final r?) 'A/c ${maskedNumber(r)}',
].join(' · ');

/// What the person does with contracts and their hours.
class ContractActions {
  ContractActions(this._ref);

  final Ref _ref;

  HoursRepository get _hours => _ref.read(hoursRepositoryProvider);

  /// Keeps [contract]; its id.
  Future<int> save(Contract contract) => _ref
      .read(contractsRepositoryProvider)
      .save(contract, at: _ref.read(clockProvider)());

  Future<void> _log(
    Contract contract,
    ContractProject project,
    CalendarDate day,
    int minutes,
  ) => _hours.log(
    client: contract.client,
    project: project.name,
    what: project.name,
    day: day,
    minutes: minutes,
    at: _ref.read(clockProvider)(),
    rateMinor: contract.hourlyMinor,
    projectId: project.id,
  );

  /// Sets [project]'s hours on [day] to [minutes]; 0 clears them. Hours
  /// already invoiced stay as they are.
  Future<void> setHours(
    ContractMonth month,
    ContractProject project,
    CalendarDate day,
    int minutes,
  ) async {
    final cell = month.cell(day, project.id!);
    if (cell.any((e) => e.invoiceId != null)) return;
    for (final e in cell.skip(minutes > 0 ? 1 : 0)) {
      await _hours.remove(e.id);
    }
    final first = cell.firstOrNull;
    if (minutes <= 0) return;
    if (first == null) {
      await _log(month.contract, project, day, minutes);
    } else {
      await _hours.update(
        HourEntry(
          id: first.id,
          client: first.client,
          project: first.project,
          what: first.what,
          day: first.day,
          minutes: minutes,
          billable: first.billable,
          rateMinor: first.rateMinor,
          projectId: first.projectId,
        ),
      );
    }
  }

  static const _targetsKey = 'contracts.fillTargets';

  /// The days the last fill of [contract] aimed for, as minutes; null
  /// for its minimum.
  Future<int?> lastTarget(Contract contract) async {
    final json = await _ref
        .read(appSettingsRepositoryProvider)
        .readJson(_targetsKey);
    return switch (json?['${contract.id}']) {
      final int m => m,
      _ => null,
    };
  }

  /// Fills [month] on [project] up to [targetMinutes] (see [daysToFill])
  /// and remembers the target for the contract; returns how many days.
  Future<int> fill(
    ContractMonth month,
    ContractProject project, {
    required int targetMinutes,
  }) async {
    final settings = _ref.read(appSettingsRepositoryProvider);
    await settings.writeJson(_targetsKey, {
      ...?await settings.readJson(_targetsKey),
      '${month.contract.id}': targetMinutes,
    });
    final days = daysToFill(
      month.contract,
      month.month,
      month.byDay,
      targetMinutes: targetMinutes,
    );
    for (final (d, minutes) in days) {
      await _log(month.contract, project, d, minutes);
    }
    return days.length;
  }

  /// Logs [minutes] on [project] today.
  Future<void> logToday(
    Contract contract,
    ContractProject project,
    int minutes,
  ) => _log(
    contract,
    project,
    CalendarDate.local(_ref.read(clockProvider)()),
    minutes,
  );

  /// Keeps [bank] as [accountId]'s bank details; empty details clear them.
  Future<void> saveBankDetails(int accountId, BankDetails bank) async {
    final settings = _ref.read(appSettingsRepositoryProvider);
    final all = {...?await settings.readJson(_bankKey)};
    if (bank.isEmpty) {
      all.remove('$accountId');
    } else {
      all['$accountId'] = bank.toJson();
    }
    await settings.writeJson(_bankKey, all);
    _ref.invalidate(bankDetailsProvider);
  }

  /// The invoice for what [month] has not billed in [currency] (the
  /// contract's by default), paid into [payTo] with its [bank] details.
  InvoiceDraft draft(
    ContractMonth month, {
    AccountInfo? payTo,
    BankDetails? bank,
    String? currency,
  }) {
    final c = month.contract;
    final bill = month.toBillIn(currency);
    String plain(int minor) =>
        formatMoney(Money(minor, currency: bill.currency), withCurrency: false);
    final today = CalendarDate.local(_ref.read(clockProvider)());
    return InvoiceDraft(
      client: c.client,
      issuedOn: today,
      dueOn: today.addDays(c.dueDays),
      billBy: BillBy.hours,
      hoursDetail: HoursDetail.project,
      withholding: c.withholdingRate == null
          ? Withholding.none
          : Withholding.deducts,
      totals: InvoiceTotals(
        feesMinor: bill.totalMinor,
        feesShownMinor: bill.totalMinor,
        costsMinor: 0,
        discountMinor: 0,
        vatMinor: 0,
        withheldMinor: bill.withheldMinor,
      ),
      lines: [
        for (final l in bill.lines)
          InvoiceLine(
            kind: InvoiceLineKind.fees,
            name: l.project.name,
            detail: bill.detail(l, plain),
            amountMinor: l.amountMinor,
            quantityMilli: c.pricing == ContractPricing.byDay
                ? roundHalfUp(l.billedMinutes * 1000, c.dayMinutes)
                : l.minutes * 1000 ~/ 60,
            unitMinor: l.rateMinor,
          ),
      ],
      hourIds: bill.entryIds,
      currency: bill.currency,
      payTo: payTo == null ? null : payToText(payTo, bank: bank),
      withholdingRate: c.withholdingRate,
    );
  }

  /// Makes [month]'s invoice in [currency]; its id. Its hours lock.
  Future<int> invoice(
    ContractMonth month, {
    AccountInfo? payTo,
    BankDetails? bank,
    String? currency,
  }) => _ref
      .read(invoicesControllerProvider)
      .create(draft(month, payTo: payTo, bank: bank, currency: currency));
}

final contractActionsProvider = Provider<ContractActions>(ContractActions.new);

/// The number the next invoice gets, such as `INV-0012`.
final nextInvoiceNumberProvider = FutureProvider<String>((ref) async {
  final settings = await ref.watch(documentSettingsProvider.future);
  return settings.invoiceLabel(
    ref.watch(activeSpaceProvider).name,
    settings.nextInvoice,
  );
});
