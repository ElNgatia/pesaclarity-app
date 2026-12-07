import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/time/clock.dart';
import '../../../data/currency/currency_service.dart'
    show currencyConverterProvider;
import '../../../data/repositories/invoices_repository.dart';
import '../../../data/repositories/tax_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/account_info.dart';
import '../../../domain/documents/invoice.dart';
import '../../../domain/documents/invoice_payment.dart';
import '../../../domain/enums.dart';
import '../../../domain/ledger/cross_currency_transfers.dart';
import '../../../domain/ledger/ledger_entry.dart';
import '../../../domain/ledger/own_transfers.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/time/calendar.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../../sales/application/sales_providers.dart';
import '../../spaces/application/spaces_providers.dart';
import 'invoice_providers.dart';

/// How much of [to] one [from] bought at [when] by the rates kept, the
/// reference for a payment; null with no rate.
FxRate? referenceRate(Ref ref, String from, String to, DateTime when) {
  if (from == to) return const FxRate(FxRate.scale);
  final converter = ref.read(currencyConverterProvider);
  final a = converter.rateOn(from, when)?.rate;
  final b = converter.rateOn(to, when)?.rate;
  if (a == null || b == null || a <= 0) return null;
  return FxRate.fromDouble(b / a);
}

/// Money in that may pay an invoice, with its account.
class MoneyInRow {
  const MoneyInRow(this.record, this.account, {this.payer});

  final TransactionInfo record;
  final AccountInfo? account;
  final String? payer;

  MoneyIn get money => MoneyIn(
    accountId: record.accountId,
    amountMinor: record.amountMinor,
    currency: record.currency,
    on: CalendarDate.local(record.occurredAt),
    payer: payer,
  );
}

OpenInvoice _open(InvoiceView v) => OpenInvoice(
  id: v.invoice.id,
  number: v.invoice.number,
  client: v.invoice.client,
  currency: v.invoice.currency,
  leftMinor: v.leftMinor,
  issuedOn: v.invoice.issuedOn,
  payToAccountId: v.invoice.payToAccountId,
);

/// The open invoices [money] may pay, best first (see [suggestInvoices]).
Future<List<List<InvoiceView>>> _suggest(Ref ref, MoneyIn money) async {
  final views = {
    for (final v in await ref.watch(invoicesProvider.future))
      if (v.status != InvoiceStatus.paid) v.invoice.id: v,
  };
  final at = money.on.startInstant;
  return [
    for (final set in suggestInvoices(
      money,
      views.values.map(_open),
      toCurrency: (minor, from, to) {
        final rate = referenceRate(ref, from, to, at);
        return rate == null
            ? null
            : convertAtRate(minor, from: from, to: to, rate: rate);
      },
    ))
      [for (final i in set) views[i.id]!],
  ];
}

Future<MoneyInRow?> _moneyIn(Ref ref, int transactionId) async {
  final detail = await ref
      .read(transactionsRepositoryProvider)
      .watchDetail(transactionId)
      .first;
  if (detail == null) return null;
  return MoneyInRow(
    detail.record,
    detail.account,
    payer: detail.payee?.displayName ?? detail.record.counterpartyName,
  );
}

/// The invoices money in [transactionId] likely pays, best first; empty
/// when it is not money in, is already taken, or outside a business.
final invoiceSuggestionsProvider = FutureProvider.autoDispose
    .family<List<List<InvoiceView>>, int>((ref, transactionId) async {
      ref.watch(ledgerChangesProvider);
      if (ref.watch(activeSpaceProvider).kind != SpaceKind.business) {
        return const [];
      }
      final row = await _moneyIn(ref, transactionId);
      if (row == null ||
          row.record.direction != TransactionDirection.inflow ||
          (await linkedMoneyIn(ref)).contains(transactionId)) {
        return const [];
      }
      return _suggest(ref, row.money);
    });

/// Unclaimed money in since [invoice] was issued that may pay it, the
/// likeliest first.
final moneyInForInvoiceProvider = FutureProvider.autoDispose
    .family<List<MoneyInRow>, int>((ref, invoiceId) async {
      ref.watch(ledgerChangesProvider);
      final views = await ref.watch(invoicesProvider.future);
      final view = views.where((v) => v.invoice.id == invoiceId).firstOrNull;
      if (view == null) return const [];
      final linked = await linkedMoneyIn(ref);
      final accounts = ref.watch(accountInfosProvider).value ?? const {};
      final entries = await ref
          .read(transactionsRepositoryProvider)
          .ledgerEntries(
            from: view.invoice.issuedOn.startInstant,
            to: ref.read(clockProvider)().add(const Duration(days: 1)),
          );
      final out = <(MoneyInRow, int)>[];
      for (final e in entries) {
        if (!e.isInflow || linked.contains(e.id)) continue;
        final row = await _moneyIn(ref, e.id);
        if (row == null) continue;
        final found = await _suggest(ref, row.money);
        final rank = found.indexWhere(
          (set) => set.any((v) => v.invoice.id == invoiceId),
        );
        final into = row.record.accountId == view.invoice.payToAccountId;
        if (rank < 0 && !into) continue;
        out.add((
          MoneyInRow(
            row.record,
            accounts[row.record.accountId],
            payer: row.payer,
          ),
          rank < 0 ? 1000 : rank,
        ));
      }
      out.sort((a, b) => a.$2.compareTo(b.$2));
      return [for (final (row, _) in out.take(8)) row];
    });

/// What the Payment screen works from: the invoices, the money that came
/// (null for a payment not in an account), the reference rate that day
/// and the year's bank costs so far.
class PaymentPlan {
  const PaymentPlan({
    required this.invoices,
    required this.year,
    this.money,
    this.reference,
  });

  final List<InvoiceView> invoices;
  final MoneyInRow? money;
  final FxRate? reference;
  final YearBankCosts year;

  /// The invoices' currency, the first's when they differ.
  String get currency => invoices.first.invoice.currency;

  /// What is left on them, in [currency].
  int get leftMinor => invoices.fold(0, (sum, v) => sum + v.leftMinor);

  /// The currency the money landed in.
  String get receivedCurrency => money?.record.currency ?? currency;
}

/// The bank costs of this year's payments that changed currency, and of
/// money held in another currency and changed into the base later.
final yearBankCostsProvider = FutureProvider.autoDispose<YearBankCosts>((
  ref,
) async {
  ref.watch(ledgerChangesProvider);
  final now = ref.watch(clockProvider)();
  final converter = ref.watch(currencyConverterProvider);
  final entries = await ref
      .watch(transactionsRepositoryProvider)
      .ledgerEntries(
        from: conversionsReadFrom(now.year),
        to: DateTime(now.year + 1),
      );
  return YearBankCosts.of(
    await ref.watch(invoicesRepositoryProvider).payments(),
    now.year,
    conversions: conversionsOf(entries, dayRatesOf(converter)),
  );
});

/// Where [yearBankCostsProvider] starts reading the ledger for [year]: a
/// conversion counts in the year its money landed, so the money out of one
/// that landed early in January may have left up to
/// [waitingTransferWindow] (the longest an own transfer pairs across)
/// before the year began.
DateTime conversionsReadFrom(int year) =>
    DateTime(year).subtract(waitingTransferWindow);

/// The own transfers in [entries] that changed money into the base,
/// both sides read, as [Conversion]s dated the day the money landed.
List<Conversion> conversionsOf(List<LedgerEntry> entries, DayRate rateOn) {
  final byId = {for (final e in entries) e.id: e};
  return [
    for (final into in entries)
      if (into.isInflow && into.originalCurrency == null)
        if (byId[into.transferPairId] case final out?)
          if (conversionBreakdown(out, into, rateOn) case final fx?)
            (
              transactionId: into.id,
              on: CalendarDate.local(into.occurredAt),
              fx: fx,
            ),
  ];
}

/// The Payment screen's plan for [key]: invoice ids joined by commas, then
/// `@` and the transaction id when the money is known (`12,13@40`).
final paymentPlanProvider = FutureProvider.autoDispose
    .family<PaymentPlan, String>((ref, key) async {
      final [ids, ...rest] = key.split('@');
      final wanted = [for (final id in ids.split(',')) ?int.tryParse(id)];
      final views = {
        for (final v in await ref.watch(invoicesProvider.future))
          v.invoice.id: v,
      };
      final invoices = [for (final id in wanted) ?views[id]];
      if (invoices.isEmpty) throw StateError('No invoice $ids');
      final transactionId = rest.isEmpty ? null : int.tryParse(rest.first);
      final money = transactionId == null
          ? null
          : await _moneyIn(ref, transactionId);
      final currency = invoices.first.invoice.currency;
      return PaymentPlan(
        invoices: invoices,
        money: money,
        reference: money == null
            ? null
            : referenceRate(
                ref,
                currency,
                money.record.currency,
                money.record.occurredAt,
              ),
        year: await ref.watch(yearBankCostsProvider.future),
      );
    });

/// The key [paymentPlanProvider] reads.
String paymentKey(Iterable<int> invoiceIds, {int? transactionId}) =>
    '${invoiceIds.join(',')}${transactionId == null ? '' : '@$transactionId'}';

/// Records payments on invoices and their withholding certificates.
class InvoicePaymentsController {
  InvoicePaymentsController(this._ref);

  final Ref _ref;

  /// Records that [plan]'s money pays its invoices: [appliedMinor] of a
  /// single invoice (all that is left on several), of which [arrivedMinor]
  /// reached the bank, at [reference] that day; [receivedMinor] on [on]
  /// when the money is not in an account. [bankCharge] counts the bank
  /// costs as a bank charge for tax.
  Future<void> record(
    PaymentPlan plan, {
    required int appliedMinor,
    required int arrivedMinor,
    required FxRate? reference,
    required bool bankCharge,
    int? receivedMinor,
    CalendarDate? on,
  }) async {
    final money = plan.money;
    final now = _ref.read(clockProvider)();
    final day = money == null
        ? on ?? CalendarDate.local(now)
        : CalendarDate.local(money.record.occurredAt);
    final received = money?.record.amountMinor ?? receivedMinor ?? arrivedMinor;
    final receivedCurrency = plan.receivedCurrency;
    final single = plan.invoices.length == 1;
    final applied = [
      for (final v in plan.invoices) single ? appliedMinor : v.leftMinor,
    ];
    final arrived = splitInProportion(arrivedMinor, applied);
    final got = splitInProportion(received, applied);
    final payments = <InvoicePayment>[];
    var postedToSale = false;
    for (final (n, v) in plan.invoices.indexed) {
      final i = v.invoice;
      final onSale =
          money != null && i.saleId != null && receivedCurrency == i.currency;
      if (onSale && !postedToSale) {
        final entry =
            (await _ref
                    .read(transactionsRepositoryProvider)
                    .ledgerEntries(
                      from: day.startInstant,
                      to: day.addDays(1).startInstant,
                    ))
                .where((e) => e.id == money.record.id)
                .firstOrNull;
        if (entry != null) {
          await _ref
              .read(salesControllerProvider)
              .customerPaidBy(entry, i.client);
          postedToSale = true;
        }
      }
      payments.add(
        InvoicePayment(
          invoiceId: i.id,
          transactionId: money?.record.id,
          paidOn: day,
          appliedMinor: applied[n],
          onSale: onSale && postedToSale,
          bankCharge: bankCharge,
          breakdown: FxBreakdown.of(
            invoiceCurrency: i.currency,
            receivedCurrency: receivedCurrency,
            invoicedMinor: applied[n],
            arrivedMinor: arrived[n],
            receivedMinor: got[n],
            reference: reference,
          ),
        ),
      );
      await _withhold(v, applied[n], day, reference);
    }
    if (money != null && !postedToSale) {
      await _ref.read(salesControllerProvider).invoiceFeesPaid(money.record.id);
    }
    await _ref.read(invoicesRepositoryProvider).addPayments(payments, at: now);
  }

  /// Once [view] is paid in full, what the client withheld is tax paid, in
  /// the base currency at [reference] when it is in another.
  Future<void> _withhold(
    InvoiceView view,
    int appliedMinor,
    CalendarDate day,
    FxRate? reference,
  ) async {
    final i = view.invoice;
    final withheld = i.totals.withheldMinor;
    if (withheld <= 0 || appliedMinor < view.leftMinor) return;
    final base = BaseCurrency.code;
    final rate = i.currency == base
        ? const FxRate(FxRate.scale)
        : referenceRate(_ref, i.currency, base, day.startInstant);
    if (rate == null) return;
    await _ref
        .read(taxRepositoryProvider)
        .withhold(
          person: i.client,
          amountMinor: convertAtRate(
            withheld,
            from: i.currency,
            to: base,
            rate: rate,
          ),
          at: day.startInstant,
        );
  }

  /// Notes [view]'s withholding certificate as come, or awaited again.
  Future<void> setCertificate(InvoiceView view, {required bool received}) =>
      _ref
          .read(invoicesRepositoryProvider)
          .setCertificate(
            view.invoice.id,
            received ? _ref.read(clockProvider)() : null,
          );
}

final invoicePaymentsControllerProvider = Provider<InvoicePaymentsController>(
  InvoicePaymentsController.new,
);

/// Invoices paid (in part or in full) whose withholding certificate has
/// not come yet.
final missingCertificatesProvider = Provider<int>((ref) {
  if (ref.watch(activeSpaceProvider).kind != SpaceKind.business) return 0;
  final views = ref.watch(invoicesProvider).value ?? const <InvoiceView>[];
  return views
      .where(
        (v) =>
            v.certificate == CertificateStatus.waiting &&
            (v.status == InvoiceStatus.paid ||
                v.status == InvoiceStatus.partPaid ||
                v.paidMinor > 0),
      )
      .length;
});
