import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/time/clock.dart';
import '../../../data/currency/currency_service.dart'
    show currencyConverterProvider;
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/documents_repository.dart';
import '../../../data/repositories/hours_repository.dart';
import '../../../data/repositories/invoices_repository.dart';
import '../../../data/repositories/quick_records_repository.dart';
import '../../../data/repositories/sales_repository.dart';
import '../../../data/repositories/tax_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/documents/invoice.dart';
import '../../../domain/documents/invoice_payment.dart';
import '../../../domain/enums.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/sales/sale_parts.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/time/calendar.dart';
import '../../documents/application/document_providers.dart';
import '../../sales/application/sales_providers.dart';
import '../../spaces/application/spaces_providers.dart';

/// An invoice with what has been paid on it.
class InvoiceView {
  const InvoiceView(
    this.invoice, {
    required this.paidMinor,
    required this.status,
    this.attached = 0,
    this.payments = const [],
  });

  final StoredInvoice invoice;
  final int paidMinor;
  final InvoiceStatus status;

  /// The payments recorded on it, oldest first.
  final List<InvoicePayment> payments;

  /// The day it was paid in full; null while open or with no payment
  /// recorded.
  CalendarDate? get paidOn =>
      status == InvoiceStatus.paid ? payments.lastOrNull?.paidOn : null;

  /// Its withholding certificate's status; null when nothing is withheld.
  CertificateStatus? get certificate => invoice.totals.withheldMinor <= 0
      ? null
      : invoice.certificateOn == null
      ? CertificateStatus.waiting
      : CertificateStatus.received;

  /// How many documents go with it.
  final int attached;

  int get leftMinor {
    final left = invoice.totals.toPayMinor - paidMinor;
    return left < 0 ? 0 : left;
  }
}

/// Every invoice, newest first, with its status today.
final invoicesProvider = FutureProvider<List<InvoiceView>>((ref) async {
  ref.watch(ledgerChangesProvider);
  final repo = ref.watch(invoicesRepositoryProvider);
  final today = CalendarDate.local(ref.watch(clockProvider)());
  final paid = await repo.paidBySale();
  final attached = await ref
      .watch(documentsRepositoryProvider)
      .attachmentCounts();
  final payments = <int, List<InvoicePayment>>{};
  for (final p in await repo.payments()) {
    payments.putIfAbsent(p.invoiceId, () => []).add(p);
  }
  return [
    for (final i in await repo.all())
      () {
        // What the client pays is the invoice less what they withhold; the
        // withheld share is paid as tax, so it counts as paid here too.
        final onSale = paid[i.saleId] ?? 0;
        final own = payments[i.id] ?? const <InvoicePayment>[];
        final apart = own
            .where((p) => !p.onSale)
            .fold(0, (sum, p) => sum + p.appliedMinor);
        final paidMinor = onSale >= i.totals.totalMinor
            ? i.totals.toPayMinor
            : onSale + apart;
        return InvoiceView(
          i,
          paidMinor: paidMinor,
          payments: own,
          attached: attached[i.id] ?? 0,
          status: invoiceStatus(
            toPayMinor: i.totals.toPayMinor,
            paidMinor: paidMinor,
            dueOn: i.dueOn,
            today: today,
          ),
        );
      }(),
  ];
});

/// What clients owe on open invoices: in the base currency, with
/// invoices in another counted at today's rate, and each other currency
/// in its own.
class OwedTotals {
  const OwedTotals({
    required this.waitingMinor,
    required this.overdueMinor,
    this.foreign = const {},
  });

  /// In the base currency, other currencies converted.
  final int waitingMinor;
  final int overdueMinor;

  /// Each other currency's waiting and overdue, in its own minor units.
  final Map<String, ({int waiting, int overdue})> foreign;

  /// Whether the base totals hold a converted amount, so are approximate.
  bool get approx => foreign.isNotEmpty;
}

/// The [OwedTotals] of [views] in [base]; [toBase] converts an amount at
/// today's rate, or gives null with no rate (it then counts only in its
/// own currency).
OwedTotals owedTotals(
  Iterable<InvoiceView> views, {
  required String base,
  required int? Function(int minor, String currency) toBase,
}) {
  var waiting = 0;
  var overdue = 0;
  final foreign = <String, ({int waiting, int overdue})>{};
  for (final v in views) {
    if (v.status == InvoiceStatus.paid) continue;
    final cur = v.invoice.currency;
    final late = v.status == InvoiceStatus.overdue;
    if (cur != base) {
      final had = foreign[cur] ?? (waiting: 0, overdue: 0);
      foreign[cur] = (
        waiting: had.waiting + v.leftMinor,
        overdue: had.overdue + (late ? v.leftMinor : 0),
      );
    }
    final inBase = cur == base ? v.leftMinor : toBase(v.leftMinor, cur);
    if (inBase == null) continue;
    waiting += inBase;
    if (late) overdue += inBase;
  }
  return OwedTotals(
    waitingMinor: waiting,
    overdueMinor: overdue,
    foreign: foreign,
  );
}

/// What clients owe on open invoices, other currencies at today's rate.
final owedTotalsProvider = Provider<OwedTotals?>((ref) {
  final views = ref.watch(invoicesProvider).value;
  if (views == null) return null;
  final converter = ref.watch(currencyConverterProvider);
  final now = ref.watch(clockProvider)();
  return owedTotals(
    views,
    base: BaseCurrency.code,
    toBase: (minor, cur) => converter.convert(minor, cur, now)?.baseMinor,
  );
});

/// How each client handles withholding tax, remembered from invoices.
class ClientWithholdingController
    extends AsyncNotifier<Map<String, Withholding>> {
  static const settingsKey = 'invoices.clientWithholding';

  @override
  Future<Map<String, Withholding>> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    return {
      for (final MapEntry(:key, :value) in (json ?? const {}).entries)
        key: ?Withholding.values.where((w) => w.name == value).firstOrNull,
    };
  }

  Future<void> remember(String client, Withholding w) async {
    final next = {...?state.value, client.trim().toLowerCase(): w};
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      for (final MapEntry(:key, :value) in next.entries) key: value.name,
    });
    state = AsyncData(next);
  }
}

final clientWithholdingProvider =
    AsyncNotifierProvider<
      ClientWithholdingController,
      Map<String, Withholding>
    >(ClientWithholdingController.new);

/// Makes invoices and settles them when a payment message matches.
class InvoicesController {
  InvoicesController(this._ref);

  final Ref _ref;
  Future<void> _matching = Future.value();

  /// Keeps [draft] as the next numbered invoice, with a credit sale for
  /// what the client owes, and returns its id.
  Future<int> create(
    InvoiceDraft draft, {
    List<PickedDocument> attachments = const [],
  }) async {
    final settings = await _ref.read(documentSettingsProvider.future);
    final space = _ref.read(activeSpaceProvider).name;
    final number = settings.invoiceLabel(space, settings.nextInvoice);
    final now = _ref.read(clockProvider)();
    final repo = _ref.read(invoicesRepositoryProvider);
    final id = await repo.create(draft, number: number, at: now);
    await _ref
        .read(documentSettingsProvider.notifier)
        .save(settings.copyWith(nextInvoice: settings.nextInvoice + 1));
    // A credit sale counts in the base currency; an invoice in another
    // currency waits for its payment instead.
    if (draft.currency == null || draft.currency == BaseCurrency.code) {
      final sale = await _ref
          .read(salesControllerProvider)
          .sell(
            [SalePart(SalePaymentMethod.credit, draft.totals.totalMinor)],
            note: 'Invoice $number',
            credit: CreditTerms(customer: draft.client, dueDate: draft.dueOn),
          );
      await repo.setSale(id, sale.saleId);
    }
    final files = _ref.read(documentsRepositoryProvider);
    for (final a in attachments) {
      await files.attach(
        id,
        name: a.name,
        mimeType: a.mimeType,
        bytes: a.bytes,
        at: now,
      );
    }
    return id;
  }

  /// The hours [invoice] billed, in order.
  Future<List<HourEntry>> hoursOf(StoredInvoice invoice) async {
    final all = await _ref
        .read(hoursRepositoryProvider)
        .between(CalendarDate(1970, 1, 1), CalendarDate(2200, 1, 1));
    return [
      for (final e in all)
        if (e.invoiceId == invoice.id) e,
    ];
  }

  /// The documents attached to [invoice], in order.
  Future<List<StoredFile>> attachmentsOf(StoredInvoice invoice) =>
      _ref.read(documentsRepositoryProvider).attachments(invoice.id);

  /// Settles open invoices from payment messages: money in that is exactly
  /// what is left to pay, from a sender whose name matches the client.
  Future<int> matchPayments() {
    final run = _matching.then((_) => _match());
    _matching = run.then<Object?>((_) => null, onError: (_) => null);
    return run;
  }

  Future<int> _match() async {
    final open = [
      for (final v in await _ref.read(invoicesProvider.future))
        if (v.status != InvoiceStatus.paid && v.paidMinor == 0) v,
    ];
    if (open.isEmpty) return 0;
    final from = open
        .map((v) => v.invoice.issuedOn)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final entries = await _ref
        .read(transactionsRepositoryProvider)
        .ledgerEntries(
          from: from.startInstant,
          to: _ref.read(clockProvider)().add(const Duration(days: 1)),
        );
    final types = {
      for (final a in await _ref.read(accountsRepositoryProvider).openings())
        a.id: a.type,
    };
    final linked = await linkedMoneyIn(_ref);
    final used = <int>{};
    var settled = 0;
    for (final v in open.reversed) {
      final i = v.invoice;
      final match = entries
          .where(
            (e) =>
                e.isInflow &&
                !linked.contains(e.id) &&
                !used.contains(e.id) &&
                (types[e.accountId] == AccountType.mpesa ||
                    types[e.accountId] == AccountType.bank) &&
                !e.occurredAt.isBefore(i.issuedOn.startInstant) &&
                e.amountMinor == i.totals.toPayMinor &&
                sameClient(e.payeeName ?? e.counterpartyName, i.client),
          )
          .firstOrNull;
      if (match == null) continue;
      used.add(match.id);
      await _ref.read(salesControllerProvider).customerPaidBy(match, i.client);
      await _ref.read(invoicesRepositoryProvider).addPayments([
        InvoicePayment(
          invoiceId: i.id,
          transactionId: match.id,
          paidOn: CalendarDate.local(match.occurredAt),
          appliedMinor: i.totals.toPayMinor,
          onSale: true,
          breakdown: FxBreakdown.of(
            invoiceCurrency: i.currency,
            receivedCurrency: i.currency,
            invoicedMinor: i.totals.toPayMinor,
            arrivedMinor: match.amountMinor,
            receivedMinor: match.amountMinor,
          ),
        ),
      ], at: _ref.read(clockProvider)());
      if (i.totals.withheldMinor > 0) {
        await _ref
            .read(taxRepositoryProvider)
            .withhold(
              person: i.client,
              amountMinor: i.totals.withheldMinor,
              at: match.occurredAt,
            );
      }
      settled++;
    }
    return settled;
  }
}

/// The money in already taken for a sale, a record or an invoice.
Future<Set<int>> linkedMoneyIn(Ref ref) async => {
  ...await ref.read(salesRepositoryProvider).linkedTransactions(),
  ...await ref.read(quickRecordsRepositoryProvider).linkedTransactions(),
  for (final p in await ref.read(invoicesRepositoryProvider).payments())
    ?p.transactionId,
};

final invoicesControllerProvider = Provider<InvoicesController>(
  InvoicesController.new,
);

/// Settles invoices as payment messages come in; the app shell keeps it.
final invoiceMatcherProvider = Provider<void>((ref) {
  if (ref.watch(activeSpaceProvider).kind != SpaceKind.business) return;
  ref.listen(ledgerChangesProvider, (_, _) async {
    try {
      await ref.read(invoicesControllerProvider).matchPayments();
    } on Object catch (error) {
      if (kDebugMode) debugPrint('Matching invoices failed: $error');
    }
  }, fireImmediately: true);
});
