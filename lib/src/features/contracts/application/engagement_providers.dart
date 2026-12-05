import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../core/time/clock.dart';
import '../../../data/repositories/engagements_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/documents/invoice.dart';
import '../../../domain/hours/contract.dart';
import '../../../domain/hours/engagement.dart';
import '../../../domain/hours/hours.dart';
import '../../../domain/tax/tax_pack.dart';
import '../../../domain/time/calendar.dart';
import '../../invoices/application/invoice_providers.dart';
import 'contract_providers.dart';

/// Every job priced as a whole, oldest first.
final engagementsProvider = FutureProvider<List<Engagement>>((ref) {
  ref.watch(ledgerChangesProvider);
  return ref.watch(engagementsRepositoryProvider).all();
});

/// One line of a job: a milestone, or what is held back.
class JobLine {
  const JobLine({
    required this.name,
    required this.amountMinor,
    this.milestone,
    this.invoice,
  });

  final String name;
  final int amountMinor;

  /// Null for what is held back.
  final Milestone? milestone;
  final InvoiceView? invoice;

  bool get paid => invoice?.status == InvoiceStatus.paid;
  bool get done => milestone?.isDone ?? invoice != null;
  bool get toInvoice => done && invoice == null;
}

/// A job with each line's amount and invoice, and what is paid.
class JobView {
  JobView(this.job, List<InvoiceView> invoices) {
    final byId = {for (final v in invoices) v.invoice.id: v};
    final amounts = jobAmounts(job);
    lines = [
      for (final (i, m) in job.milestones.indexed)
        JobLine(
          name: m.name,
          amountMinor: amounts.milestones[i],
          milestone: m,
          invoice: byId[m.invoiceId],
        ),
      if (job.retention != null)
        JobLine(
          name: 'Held back',
          amountMinor: amounts.retention,
          invoice: byId[job.retentionInvoiceId],
        ),
    ];
  }

  final Engagement job;
  late final List<JobLine> lines;

  int get paidMinor => lines.fold(
    0,
    (sum, l) => sum + (l.invoice == null ? 0 : l.invoice!.paidMinor),
  );

  /// The first milestone not done, to mark done next.
  JobLine? get next =>
      lines.where((l) => l.milestone != null && !l.done).firstOrNull;

  /// Milestones done and not invoiced yet.
  List<JobLine> get toInvoice => [
    for (final l in lines)
      if (l.milestone != null && l.toInvoice) l,
  ];
}

/// Every job with its lines and invoices.
final jobViewsProvider = FutureProvider<List<JobView>>((ref) async {
  final jobs = await ref.watch(engagementsProvider.future);
  final invoices = await ref.watch(invoicesProvider.future);
  return [for (final j in jobs) JobView(j, invoices)];
});

/// What the person does with jobs: keep them, add changes, mark
/// milestones done and invoice them.
class EngagementActions {
  EngagementActions(this._ref);

  final Ref _ref;

  EngagementsRepository get _repo => _ref.read(engagementsRepositoryProvider);

  CalendarDate get _today => CalendarDate.local(_ref.read(clockProvider)());

  Future<int> save(Engagement job) =>
      _repo.save(job, at: _ref.read(clockProvider)());

  /// Adds [change] to [job]'s price.
  Future<void> addChange(Engagement job, JobChange change) => save(
    Engagement(
      id: job.id,
      client: job.client,
      name: job.name,
      currency: job.currency,
      quoteMinor: job.quoteMinor,
      milestones: job.milestones,
      changes: [...job.changes, change],
      retention: job.retention,
      retentionDays: job.retentionDays,
      dueDays: job.dueDays,
      withholdingRate: job.withholdingRate,
      retentionInvoiceId: job.retentionInvoiceId,
    ),
  );

  Future<int> _invoice(
    Engagement job,
    String name,
    int amountMinor, {
    required String detail,
    int? dueDays,
  }) {
    final rate = job.withholdingRate;
    return _ref
        .read(invoicesControllerProvider)
        .create(
          feesInvoice(
            client: job.client,
            issuedOn: _today,
            dueDays: dueDays ?? job.dueDays,
            currency: job.currency,
            withholdingRate: rate,
            withheldMinor: rate == null
                ? 0
                : roundHalfUp(amountMinor * rate, 10000),
            lines: [
              InvoiceLine(
                kind: InvoiceLineKind.fees,
                name: '${job.name}: $name',
                detail: detail,
                amountMinor: amountMinor,
              ),
            ],
          ),
        );
  }

  String _detail(Engagement job, JobLine line) {
    final share = line.milestone?.percent ?? job.retention;
    if (line.milestone?.amountMinor != null || share == null) return job.name;
    final total = formatMoney(
      Money(job.totalMinor, currency: job.currency),
      withCurrency: false,
    );
    return '${rateText(share)} of $total';
  }

  /// Marks [line] of [view] done today, and invoices it unless [invoice]
  /// is false. Once every milestone is done, what is held back gets its
  /// own invoice, due the job's days after.
  Future<void> markDone(
    JobView view,
    JobLine line, {
    bool invoice = true,
  }) async {
    final job = view.job;
    final m = line.milestone!;
    final id = invoice
        ? await _invoice(
            job,
            line.name,
            line.amountMinor,
            detail: _detail(job, line),
          )
        : null;
    await _repo.markDone(m.id!, m.doneOn ?? _today, invoiceId: id);
    final rest = job.milestones.where((o) => o.id != m.id);
    final held = view.lines.where((l) => l.milestone == null).firstOrNull;
    if (held != null &&
        job.retentionInvoiceId == null &&
        rest.every((o) => o.isDone)) {
      final retained = await _invoice(
        job,
        'Held back',
        held.amountMinor,
        detail: _detail(job, held),
        dueDays: job.retentionDays,
      );
      await _repo.setRetentionInvoice(job.id!, retained);
    }
  }
}

final engagementActionsProvider = Provider<EngagementActions>(
  EngagementActions.new,
);

/// Something on Today's "To bill" that is not plain hours: a retainer's
/// extra hours this month, or a milestone done and not invoiced.
typedef ToBillItem = ({String label, Money amount});

/// Retainers' extra hours this month and milestones done but not
/// invoiced, for Today.
final otherToBillProvider = FutureProvider<List<ToBillItem>>((ref) async {
  final month = YearMonth.local(ref.watch(clockProvider)());
  final out = <ToBillItem>[];
  for (final c in await ref.watch(contractsProvider.future)) {
    if (!c.isRetainer) continue;
    final m = await ref.watch(
      contractMonthProvider((contract: c.id!, month: month)).future,
    );
    final bill = m?.retainer;
    if (m == null || m.retainerInvoiced || bill!.overMinutes == 0) continue;
    out.add((
      label:
          '${clientShort(c.client)} retainer extra '
          '${hoursText(bill.overMinutes)} h',
      amount: Money(bill.overageMinor, currency: c.currency),
    ));
  }
  for (final v in await ref.watch(jobViewsProvider.future)) {
    for (final l in v.toInvoice) {
      out.add((
        label: '${v.job.name}: ${l.name}',
        amount: Money(l.amountMinor, currency: v.job.currency),
      ));
    }
  }
  return out;
});
