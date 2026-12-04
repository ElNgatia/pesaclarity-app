import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/contracts_repository.dart';
import '../../../data/repositories/hours_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/account_info.dart';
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

  /// What is not invoiced yet.
  ContractBill get toBill => billContract(contract, [
    for (final e in entries)
      if (e.invoiceId == null) e,
  ]);

  /// The days billed this month so far, invoiced or not.
  int get billedMinutes => billContract(contract, entries).billedMinutes;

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

/// How [account] is printed on an invoice in full.
String payToText(AccountInfo account) => [
  account.name,
  '${account.currency} account',
  if (account.reference case final r?) 'A/c $r',
].join(' · ');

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

  /// The invoice for what [month] has not billed, paid into [payTo].
  InvoiceDraft draft(ContractMonth month, {AccountInfo? payTo}) {
    final c = month.contract;
    final bill = month.toBill;
    String plain(int minor) =>
        formatMoney(Money(minor, currency: c.currency), withCurrency: false);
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
      currency: c.currency,
      payTo: payTo == null ? null : payToText(payTo),
    );
  }

  /// Makes [month]'s invoice; its id. Its hours lock.
  Future<int> invoice(ContractMonth month, {AccountInfo? payTo}) =>
      _ref.read(invoicesControllerProvider).create(draft(month, payTo: payTo));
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
