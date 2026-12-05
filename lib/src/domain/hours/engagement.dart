import '../tax/tax_pack.dart';
import '../time/calendar.dart';
import 'contract.dart';

/// One stage of a job a client pays for when it is done: a share of the
/// job's price, or an amount of its own.
class Milestone {
  const Milestone({
    required this.name,
    this.id,
    this.percent,
    this.amountMinor,
    this.doneOn,
    this.invoiceId,
  }) : assert((percent == null) != (amountMinor == null));

  /// Null until kept.
  final int? id;
  final String name;

  /// Its share of the job's price, in basis points; null for an amount.
  final BasisPoints? percent;

  /// Its own amount, in the job's currency; null for a share.
  final int? amountMinor;

  /// When it was marked done; null until then.
  final CalendarDate? doneOn;

  /// Its invoice; null until invoiced.
  final int? invoiceId;

  bool get isDone => doneOn != null;
}

/// A change the client asked for that adds to the job's price.
class JobChange {
  const JobChange({required this.name, required this.amountMinor, this.id});

  final int? id;
  final String name;
  final int amountMinor;
}

/// A job priced as a whole: a quote, the changes added to it, and the
/// milestones it is invoiced by, with a share held back until a while after
/// the last.
class Engagement {
  const Engagement({
    required this.client,
    required this.name,
    required this.currency,
    required this.quoteMinor,
    this.id,
    this.milestones = const [],
    this.changes = const [],
    this.retention,
    this.retentionDays = 60,
    this.dueDays = 15,
    this.withholdingRate,
    this.retentionInvoiceId,
  });

  final int? id;
  final String client;
  final String name;
  final String currency;
  final int quoteMinor;
  final List<Milestone> milestones;
  final List<JobChange> changes;

  /// The share held back from the job's price, in basis points; null when
  /// none is.
  final BasisPoints? retention;

  /// Days after the last milestone that what is held back is due.
  final int retentionDays;

  /// Days after an invoice that it is due.
  final int dueDays;
  final BasisPoints? withholdingRate;

  /// The invoice for what was held back; null until made.
  final int? retentionInvoiceId;

  int get changesMinor => changes.fold(0, (sum, c) => sum + c.amountMinor);

  /// The job's price: the quote and every change.
  int get totalMinor => quoteMinor + changesMinor;

  /// Whether every milestone is done.
  bool get allDone =>
      milestones.isNotEmpty && milestones.every((m) => m.isDone);
}

/// What each of [job]'s milestones bills, in order, then what is held
/// back (0 with none). Shares apply to the job's price (quote and
/// changes); they are rounded so that together they make their exact
/// share of it: each takes the rounded running share less the ones
/// before. Amounts are minor units, halves rounded up.
({List<int> milestones, int retention}) jobAmounts(Engagement job) {
  final total = job.totalMinor;
  var running = 0;
  var given = 0;
  int share(BasisPoints p) {
    running += p;
    final upTo = roundHalfUp(total * running, 10000);
    final mine = upTo - given;
    given = upTo;
    return mine;
  }

  final milestones = [
    for (final m in job.milestones) m.amountMinor ?? share(m.percent!),
  ];
  final retention = job.retention == null ? 0 : share(job.retention!);
  return (milestones: milestones, retention: retention);
}

/// The shares [job] names, milestones and what is held back, in basis
/// points: 10000 when they make the whole price.
int sharesNamed(Engagement job) =>
    job.milestones.fold(0, (sum, m) => sum + (m.percent ?? 0)) +
    (job.retention ?? 0);

/// The day what [job] held back is due: [lastDone] plus its days.
CalendarDate retentionDue(Engagement job, CalendarDate lastDone) =>
    lastDone.addDays(job.retentionDays);
