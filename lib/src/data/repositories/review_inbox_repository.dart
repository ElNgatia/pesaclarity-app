import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/accounts/mpesa_family.dart' show pochiAskReason;
import '../../domain/accounts/mpesa_lines.dart' show whichLineReason;
import '../../domain/reader/notice_format.dart';
import '../database/app_database.dart';
import '../database/database_providers.dart';

/// Messages from selected senders that no parser rule understood.
abstract interface class ReviewInboxRepository {
  /// Items waiting to be checked, oldest first: not those set aside (see
  /// [watchSetAside]).
  Stream<List<ReviewItem>> watchPending();

  /// Items waiting to be checked now, oldest first.
  Future<List<ReviewItem>> pending();

  /// Messages kept but set aside, newest first: those no rule read that are
  /// in a format the person said is not money (see [setAsideNotice]). Their
  /// text stays until they are checked, so one that is money can be added.
  Stream<List<ReviewItem>> watchSetAside();

  /// Messages set aside now, newest first.
  Future<List<ReviewItem>> setAside();

  /// Stores a message for review unless one with the same [messageHash] was
  /// stored before, even if since resolved. A message no rule read, in a
  /// format the person said is not money, is stored set aside. Returns
  /// whether it was added to wait to be checked.
  Future<bool> addIfNew({
    required String institutionId,
    required String sender,
    required DateTime receivedAt,
    required String messageHash,
    required String body,
    required String reason,
  });

  /// Marks item [id] as dealt with and deletes its message text.
  Future<void> resolve(int id);

  /// Clears [item], which the person said is not money. When it is a
  /// notice ([noticeFormat]) no rule read, its format is remembered for its
  /// institution: the others waiting in that format, and later ones, are
  /// set aside. Says how many others it set aside, and how to undo it.
  Future<NotMoney> setAsideNotice(ReviewItem item);

  /// Forgets the format of [item], which the person said is money, if it
  /// was remembered as a notice: the messages set aside in it wait to be
  /// checked again. Returns how many others came back.
  Future<int> bringBack(ReviewItem item);
}

class DriftReviewInboxRepository implements ReviewInboxRepository {
  DriftReviewInboxRepository(this._db, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  @override
  Stream<List<ReviewItem>> watchPending() =>
      _waiting().watch().map((rows) => _split(rows).toCheck).distinct(_same);

  @override
  Future<List<ReviewItem>> pending() async =>
      _split(await _waiting().get()).toCheck;

  @override
  Stream<List<ReviewItem>> watchSetAside() =>
      _waiting().watch().map((rows) => _split(rows).setAside).distinct(_same);

  @override
  Future<List<ReviewItem>> setAside() async =>
      _split(await _waiting().get()).setAside;

  /// Every item not dealt with yet, oldest first, each with the notice
  /// formats set aside, so a watch hears of a format remembered or
  /// forgotten as well.
  JoinedSelectStatement<HasResultSet, dynamic> _waiting() =>
      _db.select(_db.reviewItems).join([
          leftOuterJoin(
            _db.appSettings,
            _db.appSettings.key.equals(_noticesKey),
          ),
        ])
        ..where(_db.reviewItems.resolvedAt.isNull())
        ..orderBy([OrderingTerm.asc(_db.reviewItems.receivedAt)]);

  ({List<ReviewItem> toCheck, List<ReviewItem> setAside}) _split(
    List<TypedResult> rows,
  ) {
    final notices = _decode(
      rows.firstOrNull?.readTableOrNull(_db.appSettings)?.value,
    );
    final toCheck = <ReviewItem>[];
    final setAside = <ReviewItem>[];
    for (final row in rows) {
      final item = row.readTable(_db.reviewItems);
      (_isSetAside(item, notices) ? setAside : toCheck).add(item);
    }
    return (toCheck: toCheck, setAside: setAside.reversed.toList());
  }

  @override
  Future<bool> addIfNew({
    required String institutionId,
    required String sender,
    required DateTime receivedAt,
    required String messageHash,
    required String body,
    required String reason,
  }) async {
    final notices = await _notices();
    final row = await _db
        .into(_db.reviewItems)
        .insertReturningOrNull(
          ReviewItemsCompanion.insert(
            institutionId: institutionId,
            sender: sender,
            receivedAt: receivedAt,
            messageHash: messageHash,
            body: Value(body),
            reason: reason,
          ),
          onConflict: DoNothing(target: [_db.reviewItems.messageHash]),
        );
    return row != null && !_isSetAside(row, notices);
  }

  @override
  Future<void> resolve(int id) =>
      (_db.update(_db.reviewItems)..where((r) => r.id.equals(id))).write(
        ReviewItemsCompanion(
          body: const Value(null),
          resolvedAt: Value(_clock()),
        ),
      );

  @override
  Future<NotMoney> setAsideNotice(ReviewItem item) => _db.transaction(() async {
    final format = _unread(item.reason) ? noticeFormat(item.body ?? '') : null;
    final same = format == null
        ? 0
        : _like(item, format, await pending()).length;
    await resolve(item.id);
    final notices = await _notices();
    // A format remembered before, as for a message opened from those set
    // aside, stays on undo.
    final remembers =
        format != null &&
        !(notices[item.institutionId]?.contains(format) ?? false);
    if (remembers) {
      await _save({
        ...notices,
        item.institutionId: {...?notices[item.institutionId], format},
      });
    }
    return NotMoney(
      more: same,
      undo: () => _db.transaction(() async {
        await _putBack(item);
        if (remembers) await bringBack(item);
      }),
    );
  });

  /// [item] waiting again, with its message text, as before [resolve].
  Future<void> _putBack(ReviewItem item) =>
      (_db.update(_db.reviewItems)..where((r) => r.id.equals(item.id))).write(
        ReviewItemsCompanion(
          body: Value(item.body),
          resolvedAt: const Value(null),
        ),
      );

  @override
  Future<int> bringBack(ReviewItem item) => _db.transaction(() async {
    final format = noticeFormat(item.body ?? '');
    final notices = await _notices();
    final formats = notices[item.institutionId];
    if (format == null || formats == null || !formats.contains(format)) {
      return 0;
    }
    final back = _like(item, format, await setAside()).length;
    await _save({
      ...notices,
      item.institutionId: {...formats}..remove(format),
    });
    return back;
  });

  /// The others among [items] from [item]'s institution in [format].
  Iterable<ReviewItem> _like(
    ReviewItem item,
    String format,
    List<ReviewItem> items,
  ) => items.where(
    (other) =>
        other.id != item.id &&
        other.institutionId == item.institutionId &&
        _unread(other.reason) &&
        noticeFormat(other.body ?? '') == format,
  );

  /// The notice formats set aside, by institution.
  Future<Map<String, Set<String>>> _notices() async {
    final row = await (_db.select(
      _db.appSettings,
    )..where((t) => t.key.equals(_noticesKey))).getSingleOrNull();
    return _decode(row?.value);
  }

  Future<void> _save(Map<String, Set<String>> notices) => _db
      .into(_db.appSettings)
      .insertOnConflictUpdate(
        AppSettingsCompanion.insert(
          key: _noticesKey,
          value: jsonEncode({
            for (final MapEntry(:key, :value) in notices.entries)
              if (value.isNotEmpty) key: value.toList(),
          }),
        ),
      );
}

/// Where the notice formats set aside are kept: fingerprints, never text.
const _noticesKey = 'review_notice_formats';

Map<String, Set<String>> _decode(String? value) {
  if (value == null) return {};
  try {
    return {
      for (final MapEntry(:key, :value)
          in (jsonDecode(value) as Map<String, Object?>).entries)
        if (value is List) key: {...value.whereType<String>()},
    };
  } on Object {
    return {};
  }
}

/// A message no rule read. One the readers did read, waiting only for its
/// M-Pesa line or its Pochi la Biashara, is a payment, never set aside.
bool _unread(String reason) =>
    reason != whichLineReason && reason != pochiAskReason;

/// Whether [item] is set aside: no rule read it, and it is in a format the
/// person said is not money.
bool _isSetAside(ReviewItem item, Map<String, Set<String>> notices) {
  if (!_unread(item.reason)) return false;
  final formats = notices[item.institutionId];
  if (formats == null) return false;
  final format = noticeFormat(item.body ?? '');
  return format != null && formats.contains(format);
}

bool _same(List<ReviewItem> a, List<ReviewItem> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

final reviewInboxRepositoryProvider = Provider<ReviewInboxRepository>(
  (ref) => DriftReviewInboxRepository(ref.watch(appDatabaseProvider)),
);

/// The unanswered "Add Pochi la Biashara?" items in [db] that kept their
/// text, oldest first.
Future<List<ReviewItem>> pochiAskItems(AppDatabase db) =>
    (db.select(db.reviewItems)
          ..where(
            (r) =>
                r.reason.equals(pochiAskReason) &
                r.resolvedAt.isNull() &
                r.body.isNotNull(),
          )
          ..orderBy([(r) => OrderingTerm.asc(r.receivedAt)]))
        .get();

/// Every change to the review items or the settings in [db].
Stream<void> reviewAndSettingsUpdates(AppDatabase db) => db.tableUpdates(
  TableUpdateQuery.onAllTables([db.reviewItems, db.appSettings]),
);
