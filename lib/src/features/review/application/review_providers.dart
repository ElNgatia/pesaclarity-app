import 'package:drift/drift.dart' show Value;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ujumbe/ujumbe.dart' show SmsMessage;

import '../../../core/ml/rayo_retry.dart';
import '../../../data/database/app_database.dart';
import '../../../data/mappers/review_mappers.dart';
import '../../../data/repositories/accounts_repository.dart';
import '../../../data/repositories/reader_templates_repository.dart';
import '../../../data/repositories/review_inbox_repository.dart';
import '../../../data/repositories/transactions_repository.dart';
import '../../../domain/accounts/mpesa_family.dart' show pochiAskReason;
import '../../../domain/accounts/mpesa_lines.dart' show whichLineReason;
import '../../../domain/reader/fuliza_wording.dart';
import '../../../domain/reader/message_reading.dart';
import '../../../domain/reader/notice_format.dart';
import '../../../domain/reader/reader_tokens.dart';
import '../../../domain/reader/reading_template.dart';
import '../../../domain/review/review_item_info.dart';
import '../../accounts/application/mpesa_lines_providers.dart';
import '../../accounts/domain/institution.dart';
import '../../ask/data/ask_model_store.dart' show AssetReader;
import '../../sms/application/sms_capture_providers.dart';
import '../data/rayo_reader_runtime.dart';
import '../data/reader_store.dart';
import 'review_draft.dart';
import 'skip_providers.dart';
import 'sort_from_providers.dart';

/// Opens `reader.weights` on rayo, the same in every build. Where rayo's
/// library cannot load, the review inbox uses the rules reader. Override
/// with null to use the rules only, or with a fake in tests.
final readerRuntimeOpenerProvider = Provider<ReaderRuntimeOpener?>(
  (ref) => openMessageReader,
);

/// Reads the bundled reader files; null when absent.
final readerAssetReaderProvider = Provider<AssetReader>(
  (ref) => (path) async {
    try {
      final data = await rootBundle.load(path);
      return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    } on Object {
      return null;
    }
  },
);

/// The trained reader (`assets/models/reader/reader.weights`) when bundled
/// and rayo runs it, else the rules reader. Loaded the first time a message
/// needs reading.
final messageReaderProvider = FutureProvider<MessageReader>(
  retry: noRetryOnRayoFailure,
  (ref) async {
    final reader = await loadReader(
      readAsset: ref.watch(readerAssetReaderProvider),
      openRuntime: ref.watch(readerRuntimeOpenerProvider),
    );
    ref.onDispose(reader.close);
    return reader;
  },
);

/// Messages waiting to be checked, oldest first.
///
/// A message whose M-Pesa line could not be told waits for "Which line was
/// this?" instead, unless the person asked not to be asked. A message into
/// a Pochi la Biashara not added yet waits for its question (decision 0026
/// item 5), never here.
final pendingReviewProvider = StreamProvider<List<ReviewItemInfo>>((ref) {
  final asking = ref.watch(askWhichLineProvider).value ?? true;
  // Skipped messages wait in Profile › Sorting › Skipped instead.
  final skipped = ref.watch(skippedKeysProvider);
  // Older messages than where sorting starts are set aside, not deleted.
  final from = ref.watch(sortFromProvider).value ?? const SortFrom();
  return ref
      .watch(reviewInboxRepositoryProvider)
      .watchPending()
      .map(
        (items) => [
          for (final item in items.map((i) => i.toInfo()))
            if (item.reason != pochiAskReason &&
                (!asking || item.reason != whichLineReason) &&
                !skipped.contains(skippedMessageKey(item.id)) &&
                from.asksMessage(item))
              item,
        ],
      );
});

/// Messages waiting for "Which line was this?", oldest first; none once the
/// person asked not to be asked.
final whichLineItemsProvider = StreamProvider<List<ReviewItemInfo>>((ref) {
  final asking = ref.watch(askWhichLineProvider).value ?? true;
  if (!asking) return Stream.value(const []);
  return ref
      .watch(reviewInboxRepositoryProvider)
      .watchPending()
      .map(
        (items) => [
          for (final item in items)
            if (item.reason == whichLineReason) item.toInfo(),
        ],
      );
});

/// Messages set aside, newest first: in a format the person said is not
/// money. One that is money can still be added, which brings the rest in
/// its format back to check.
final setAsideReviewProvider = StreamProvider<List<ReviewItemInfo>>(
  (ref) => ref
      .watch(reviewInboxRepositoryProvider)
      .watchSetAside()
      .map((items) => [for (final i in items) i.toInfo()]),
);

/// Review item [id], waiting to be checked or set aside; null once it is
/// gone or while it loads.
final reviewItemProvider = Provider.family<ReviewItemInfo?, int>((ref, id) {
  for (final items in [
    ref.watch(pendingReviewProvider).value,
    ref.watch(setAsideReviewProvider).value,
  ]) {
    for (final item in items ?? const <ReviewItemInfo>[]) {
      if (item.id == id) return item;
    }
  }
  return null;
});

/// What the reader makes of review item [id]'s message, or null once the
/// item is gone or while the reader loads.
final reviewReadingProvider = Provider.family<MessageReading?, int>((ref, id) {
  final reader = ref.watch(messageReaderProvider).value;
  final item = ref.watch(reviewItemProvider(id));
  if (reader == null || item == null) return null;
  return reader.read(item.body ?? '');
});

/// Adds checked messages to the ledger or sets them aside.
class ReviewController {
  ReviewController(this._ref);

  final Ref _ref;

  Institution? _institution(String id) {
    for (final i in _ref.read(institutionCatalogueProvider)) {
      if (i.id == id) return i;
    }
    return null;
  }

  /// Adds [draft] for [item] and clears the message text. With [sameWay],
  /// keeps the layout so later messages like it are read without asking;
  /// only fields the person left as suggested become part of it, and the
  /// other messages waiting here from the same sender are read again with
  /// it at once. A format remembered as not money is forgotten, so the
  /// messages set aside in it come back to check. Returns how many it read
  /// again and how many came back.
  Future<({int read, int back})> confirm(
    ReviewItemInfo item,
    ReviewDraft draft, {
    required MessageReading reading,
    required bool sameWay,
  }) async {
    final institution = _institution(item.institutionId);
    if (institution == null || !draft.isComplete) return (read: 0, back: 0);
    final when = draft.occurredAt(item.receivedAt);
    final currency = draft.currency ?? institution.pack.currency;
    final accountId = await _ref
        .read(accountsRepositoryProvider)
        .accountForInstitution(
          institution.id,
          name: institution.name,
          type: institution.type,
          openingDate: when,
          currency: currency,
        );
    await _ref.read(transactionsRepositoryProvider).addNew([
      draft.toTransaction(
        accountId: accountId,
        receivedAt: item.receivedAt,
        messageHash: item.messageHash,
        currency: currency,
        ledgerKind: item.body == null ? null : fulizaKindIn(item.body!),
      ),
    ]);
    final body = item.body;
    var learned = false;
    if (sameWay && body != null) {
      final template = learnTemplate(body, reading, draft);
      if (template != null) {
        await _ref
            .read(readerTemplatesRepositoryProvider)
            .add(item.institutionId, template);
        learned = true;
      }
    }
    final inbox = _ref.read(reviewInboxRepositoryProvider);
    final waiting = {for (final i in await inbox.pending()) i.id};
    await inbox.bringBack(item.toRow());
    await inbox.resolve(item.id);
    final read = learned ? await readWaitingAgain(institution) : 0;
    final back = [
      for (final i in await inbox.pending())
        if (!waiting.contains(i.id)) i,
    ].length;
    return (read: read, back: back);
  }

  /// Reads the messages from [institution] still waiting here again, the
  /// way a newly arrived message is read, so those that fit a saved layout
  /// are added and leave. One already stored adds nothing. Returns how many
  /// left.
  Future<int> readWaitingAgain(Institution institution) async {
    final inbox = _ref.read(reviewInboxRepositoryProvider);
    final waiting = [
      for (final i in await inbox.pending())
        if (i.institutionId == institution.id &&
            i.body != null &&
            i.reason != whichLineReason &&
            i.reason != pochiAskReason)
          i,
    ];
    if (waiting.isEmpty) return 0;
    await _ref
        .read(smsIngestorProvider)
        .ingest(
          [
            for (final i in waiting)
              SmsMessage(
                sender: i.sender,
                body: i.body!,
                receivedAt: i.receivedAt,
              ),
          ],
          [institution],
        );
    final still = {for (final i in await inbox.pending()) i.id};
    return waiting.where((i) => !still.contains(i.id)).length;
  }

  /// The account [item]'s messages feed, made the first time it is needed.
  Future<int?> messageAccount(ReviewItemInfo item, {String? currency}) async {
    final institution = _institution(item.institutionId);
    if (institution == null) return null;
    return _ref
        .read(accountsRepositoryProvider)
        .accountForInstitution(
          institution.id,
          name: institution.name,
          type: institution.type,
          openingDate: item.receivedAt,
          currency: currency ?? institution.pack.currency,
        );
  }

  /// Adds [item] as money moved between the person's own accounts: out of
  /// the message's account into [otherAccountId] when [messageIsFrom], else
  /// the other way. It pairs at once with [partnerId] when the other side is
  /// already here. Else, as naming the account on a transaction does, an
  /// account that gets no messages, such as cash, gets its side at once, and
  /// another waits up to three days for it. Returns the new transaction's
  /// id, or null when the accounts are the same.
  Future<int?> confirmOwnTransfer(
    ReviewItemInfo item, {
    required bool messageIsFrom,
    required int otherAccountId,
    required int amountMinor,
    required int feeMinor,
    required DateTime at,
    required String currency,
    int? partnerId,
  }) async {
    final own = await messageAccount(item, currency: currency);
    if (own == null || own == otherAccountId) return null;
    final transactions = _ref.read(transactionsRepositoryProvider);
    final id = await transactions.add(
      TransactionsCompanion.insert(
        accountId: own,
        occurredAt: at,
        amountMinor: amountMinor,
        direction: messageIsFrom
            ? TransactionDirection.outflow
            : TransactionDirection.inflow,
        kind: const Value(TransactionKind.bank),
        feeMinor: Value(messageIsFrom ? feeMinor : 0),
        currency: Value(currency),
        source: TransactionSource.sms,
        messageHash: Value(item.messageHash),
        transferAccountId: Value(otherAccountId),
      ),
    );
    if (partnerId != null) {
      await transactions.match(
        messageIsFrom ? id : partnerId,
        messageIsFrom ? partnerId : id,
      );
    } else {
      await transactions.setTransferAccount(id, otherAccountId);
    }
    await _ref.read(reviewInboxRepositoryProvider).resolve(item.id);
    return id;
  }

  /// Clears [item]: it holds no transaction. A notice sets the others
  /// waiting in the same format aside with it, and later ones. Says how many
  /// others it set aside, and how to put back exactly what it did.
  Future<NotMoney> dismiss(ReviewItemInfo item) =>
      _ref.read(reviewInboxRepositoryProvider).setAsideNotice(item.toRow());
}

/// A template from the fields of [reading] whose values the person kept in
/// [draft]. Null when the amount was changed, since its place in the
/// message is then unknown.
ReadingTemplate? learnTemplate(
  String message,
  MessageReading reading,
  ReviewDraft draft,
) {
  final suggested = ReviewDraft.fromReading(reading);
  final kept = <ReaderField>{
    if (draft.amountMinor == suggested.amountMinor) ReaderField.amount,
    if (draft.counterparty == suggested.counterparty) ReaderField.counterparty,
    if (draft.date == suggested.date) ReaderField.date,
    if (draft.minutes == suggested.minutes) ReaderField.time,
    ReaderField.balance,
    ReaderField.reference,
    ReaderField.fee,
  };
  final tokens = tokenise(message);
  final spans = <ReaderField, (int, int)>{};
  for (final f in reading.fields.values) {
    final range = tokenRange(tokens, f.start, f.end);
    if (kept.contains(f.field) && range != null) spans[f.field] = range;
  }
  return ReadingTemplate.learn(message, draft.kind, spans);
}

final reviewControllerProvider = Provider<ReviewController>(
  ReviewController.new,
);
