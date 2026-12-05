import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ujumbe/ujumbe.dart';

import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/database/space_databases.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/institutions_repository.dart';
import '../../../data/repositories/message_reads_repository.dart';
import '../../../domain/spaces/space.dart';
import '../../../domain/time/calendar.dart';
import '../../accounts/application/institution_catalogue.dart';
import '../../accounts/application/my_accounts_providers.dart';
import '../../categoriser/application/auto_categoriser.dart';
import '../../categoriser/application/categoriser_providers.dart';
import '../data/sms_source.dart';
import 'scan_range_provider.dart';
import 'sms_capture_providers.dart';
import 'sms_ingestor.dart';

/// The readers' versions: the engine's and each pack's, by pack id.
@immutable
class ReaderVersions {
  const ReaderVersions(this.engine, this.packs);

  /// The readers this app has for [selected].
  factory ReaderVersions.of(List<Institution> selected) => ReaderVersions(
    engineVersion,
    {for (final i in selected) i.id: i.pack.version},
  );

  static ReaderVersions? fromJson(Object? json) {
    if (json is! Map) return null;
    final engine = json['engine'];
    final packs = json['packs'];
    if (engine is! String || packs is! Map) return null;
    return ReaderVersions(engine, {
      for (final MapEntry(:key, :value) in packs.entries)
        if (key is String && value is String) key: value,
    });
  }

  final String engine;
  final Map<String, String> packs;

  /// Whether these readers are newer than [last]: a newer engine, or a
  /// newer pack for an account [last] read. A pack [last] never read is not
  /// newer: a newly ticked account is read in full by the next scan anyway.
  bool newerThan(ReaderVersions last) {
    if (_compare(engine, last.engine) > 0) return true;
    for (final MapEntry(key: id, value: version) in packs.entries) {
      final before = last.packs[id];
      if (before != null && _compare(version, before) > 0) return true;
    }
    return false;
  }

  /// [last]'s packs with these on top, for accounts read now and before.
  ReaderVersions over(ReaderVersions? last) =>
      ReaderVersions(engine, {...?last?.packs, ...packs});

  Map<String, Object?> toJson() => {'engine': engine, 'packs': packs};

  static int _compare(String a, String b) {
    try {
      return compareVersions(a, b);
    } on FormatException {
      return a.compareTo(b);
    }
  }
}

/// The last time every message was read: by which readers, and, after a
/// read in full, when, how many messages, and what changed.
@immutable
class LastRead {
  const LastRead({
    required this.readers,
    this.at,
    this.messages = 0,
    this.added = 0,
    this.updated = 0,
    this.firstChange,
    this.lastChange,
    this.changedAccounts = const {},
  });

  static LastRead? fromJson(Map<String, Object?>? json) {
    final readers = ReaderVersions.fromJson(json?['readers']);
    if (json == null || readers == null) return null;
    int count(String key) => switch (json[key]) {
      final int n => n,
      _ => 0,
    };
    DateTime? when(String key) => switch (json[key]) {
      final String s => DateTime.tryParse(s),
      _ => null,
    };
    return LastRead(
      readers: readers,
      at: when('at'),
      messages: count('messages'),
      added: count('added'),
      updated: count('updated'),
      firstChange: when('firstChange'),
      lastChange: when('lastChange'),
      changedAccounts: {
        for (final id in json['changedAccounts'] as List? ?? const [])
          if (id is int) id,
      },
    );
  }

  final ReaderVersions readers;

  /// When it started; null when only the readers were noted.
  final DateTime? at;
  final int messages;
  final int added;
  final int updated;

  /// The earliest and latest of the transactions added or updated.
  final DateTime? firstChange;
  final DateTime? lastChange;
  final Set<int> changedAccounts;

  bool get changedAny => added + updated > 0;

  Map<String, Object?> toJson() => {
    'readers': readers.toJson(),
    if (at != null) 'at': at!.toUtc().toIso8601String(),
    'messages': messages,
    'added': added,
    'updated': updated,
    if (firstChange != null)
      'firstChange': firstChange!.toUtc().toIso8601String(),
    if (lastChange != null) 'lastChange': lastChange!.toUtc().toIso8601String(),
    'changedAccounts': changedAccounts.toList(),
  };
}

/// What reading again found on its own, for the card on Home, until it is
/// closed.
@immutable
class ReadAgainNotice {
  const ReadAgainNotice({
    required this.added,
    required this.updated,
    required this.institutionIds,
  });

  static ReadAgainNotice? fromJson(Map<String, Object?>? json) {
    final added = json?['added'];
    final updated = json?['updated'];
    final ids = json?['institutions'];
    if (added is! int || updated is! int || ids is! List) return null;
    if (added + updated == 0) return null;
    return ReadAgainNotice(
      added: added,
      updated: updated,
      institutionIds: [
        for (final id in ids)
          if (id is String) id,
      ],
    );
  }

  final int added;
  final int updated;

  /// The accounts whose messages gave something new or changed.
  final List<String> institutionIds;

  Map<String, Object?> toJson() => {
    'added': added,
    'updated': updated,
    'institutions': institutionIds,
  };
}

/// Where reading again is. [noAccounts] and [noAccess] are a read the
/// person asked for that could not start: no account is on in this space,
/// or the app may not read messages.
enum ReadAgainStage { idle, reading, finished, failed, noAccounts, noAccess }

/// Where reading messages again has got to.
@immutable
class ReadAgainState {
  const ReadAgainState(
    this.stage, {
    this.done = 0,
    this.total = 0,
    this.summary = const SmsIngestSummary(),
    this.at,
  });

  static const idle = ReadAgainState(ReadAgainStage.idle);

  final ReadAgainStage stage;

  /// Messages read so far, of [total], while reading.
  final int done;
  final int total;

  /// What the read that finished found, and when it started.
  final SmsIngestSummary summary;
  final DateTime? at;

  bool get reading => stage == ReadAgainStage.reading;
}

/// Reads every message of the ticked accounts again, from the start of the
/// chosen range, with the readers this app has: through the same scan as
/// every other read, so nothing is stored twice and what the person set
/// stays (see [SmsIngestor.ingest]).
///
/// Lives as long as the app, so a read keeps going when the person leaves
/// the screen that started it.
class ReadAgainController extends Notifier<ReadAgainState> {
  static const settingsKey = 'sms.lastRead';
  static const noticeKey = 'sms.readAgainNotice';

  @override
  ReadAgainState build() => ReadAgainState.idle;

  /// Reads every message again, as the person asked. Does nothing while a
  /// read is going. With no account on, or no access to messages, the
  /// state says so ([ReadAgainStage.noAccounts], [ReadAgainStage.noAccess]).
  Future<void> readAgain() async {
    await _run(automatic: false);
  }

  /// Reads messages again from [since] on, as a notice from the team asks
  /// (say, after a bank changed its messages). Works like the automatic read:
  /// a note on Home says what changed, if anything did. Returns whether the
  /// read ran, so a notice that could not be handled asks again later.
  Future<bool> readSince(DateTime since) => _run(automatic: true, since: since);

  /// Reads every message again on its own when the readers are newer than
  /// the ones that last read them all. A note on Home says what changed,
  /// if anything did.
  ///
  /// Also once for accounts whose messages can print neither a time nor a
  /// code ([repeatsKey]): earlier versions kept only the first of two such
  /// payments whose messages read the same, and the inbox still has the
  /// others.
  Future<void> readIfNewer(List<Institution> selected) async {
    if (selected.isEmpty || state.reading) return;
    final last = await _last();
    final current = ReaderVersions.of(selected);
    final repeats = await _repeatsUnread(selected);
    if (last == null) {
      // Messages read before the readers were noted: read them again once.
      if (!await ref.read(messageReadsRepositoryProvider).hasUnnotedReads()) {
        await _save(LastRead(readers: current));
        await _noteRepeatsRead();
        return;
      }
    } else if (!current.newerThan(last.readers) && !repeats) {
      return;
    }
    if (await _run(automatic: true)) await _noteRepeatsRead();
  }

  /// Where a space notes that its messages were read again since payments
  /// whose messages read the same are told apart by when they arrived.
  static const repeatsKey = 'sms.repeatsRead';

  /// Whether [selected] has an account whose messages can print neither a
  /// time nor a code, and its messages were not read again since.
  Future<bool> _repeatsUnread(List<Institution> selected) async {
    final repeats = selected.any(
      (i) => i.pack.rules.any(
        (r) =>
            !r.pattern.pattern.contains('(?<time>') &&
            !r.pattern.pattern.contains('(?<receipt>'),
      ),
    );
    if (!repeats) return false;
    final done = await ref
        .read(appSettingsRepositoryProvider)
        .readJson(repeatsKey);
    return done == null;
  }

  Future<void> _noteRepeatsRead() => ref
      .read(appSettingsRepositoryProvider)
      .writeJson(repeatsKey, {'done': true});

  /// Notes a read of every message by [selected]'s readers, as the first
  /// scan is, so they are not read again until the readers are newer.
  Future<void> noteFullRead(
    List<Institution> selected, {
    required DateTime at,
    required int messages,
  }) async {
    if (selected.isEmpty) return;
    final last = await _last();
    await _save(
      LastRead(
        readers: ReaderVersions.of(selected).over(last?.readers),
        at: at,
        messages: messages,
      ),
    );
    // Read by these readers, so nothing like it was dropped.
    await _noteRepeatsRead();
  }

  Future<bool> _run({required bool automatic, DateTime? since}) async {
    if (state.reading) return false;
    state = const ReadAgainState(ReadAgainStage.reading);
    try {
      final ids = await ref.read(institutionsRepositoryProvider).selectedIds();
      final selected = institutionsReadWith(
        ref.read(institutionCatalogueProvider),
        ids,
      );
      final source = ref.read(smsSourceProvider);
      // Asked for and not started: say why, never just go back to idle.
      final stopped = selected.isEmpty
          ? ReadAgainStage.noAccounts
          : await source.access() != SmsAccess.granted
          ? ReadAgainStage.noAccess
          : null;
      if (stopped != null) {
        if (ref.mounted) {
          state = automatic ? ReadAgainState.idle : ReadAgainState(stopped);
        }
        return false;
      }
      final at = ref.read(clockProvider)();
      final range = await ref.read(scanRangeProvider.future);
      var total = 0;
      final summary = await ref
          .read(smsScanServiceProvider)
          .scan(
            selected,
            from: _later(
              range.firstDay(CalendarDate.local(at))?.startInstant,
              since,
            ),
            again: true,
            onProgress: (done, all) {
              total = all;
              if (ref.mounted) {
                state = ReadAgainState(
                  ReadAgainStage.reading,
                  done: done,
                  total: all,
                );
              }
            },
          );
      if (summary.added > 0) _categorise();
      final changes = summary.changes;
      final last = await _last();
      final times = [for (final c in changes) c.at]..sort();
      // A read from a day on is not a read of everything: the readers that
      // last read every message stay as they were.
      if (since == null) {
        await _save(
          LastRead(
            readers: ReaderVersions.of(selected).over(last?.readers),
            at: at,
            messages: total,
            added: summary.added,
            updated: summary.updated,
            firstChange: times.firstOrNull,
            lastChange: times.lastOrNull,
            changedAccounts: {for (final c in changes) c.accountId},
          ),
        );
      }
      if (automatic && changes.isNotEmpty) {
        final ids = {for (final c in changes) c.institutionId};
        await ref
            .read(appSettingsRepositoryProvider)
            .writeJson(
              noticeKey,
              ReadAgainNotice(
                added: summary.added,
                updated: summary.updated,
                institutionIds: [
                  for (final i in ref.read(institutionCatalogueProvider))
                    if (ids.contains(i.id)) i.id,
                ],
              ).toJson(),
            );
        ref.invalidate(readAgainNoticeProvider);
      }
      if (!ref.mounted) return true;
      state = automatic
          ? ReadAgainState.idle
          : ReadAgainState(
              ReadAgainStage.finished,
              summary: summary,
              total: total,
              at: at,
            );
    } on Object catch (error) {
      if (kDebugMode) debugPrint('Reading messages again failed: $error');
      if (ref.mounted) {
        state = automatic
            ? ReadAgainState.idle
            : const ReadAgainState(ReadAgainStage.failed);
      }
      return false;
    }
    return true;
  }

  static DateTime? _later(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  void _categorise() {
    final suggester = ref.read(categorySuggesterProvider);
    if (suggester != null) {
      unawaited(ref.read(autoCategoriserProvider).autoCategorise(suggester));
    }
  }

  Future<LastRead?> _last() async => LastRead.fromJson(
    await ref.read(appSettingsRepositoryProvider).readJson(settingsKey),
  );

  Future<void> _save(LastRead last) async {
    await ref
        .read(appSettingsRepositoryProvider)
        .writeJson(settingsKey, last.toJson());
    ref.invalidate(lastReadProvider);
  }
}

final readAgainControllerProvider =
    NotifierProvider<ReadAgainController, ReadAgainState>(
      ReadAgainController.new,
    );

/// Accounts another space reads while none is on in this one: what the
/// read-again card names when there is nothing to read here. The first
/// reader, Personal first, with the accounts it reads; null when no other
/// space reads one. Only for showing: capture keeps to
/// [selectedInstitutionsProvider].
final readElsewhereProvider = FutureProvider<ReadElsewhere?>((ref) async {
  ref.watch(activeSpaceIdProvider);
  ref.watch(selectedInstitutionIdsProvider);
  final readers = await ref.watch(spaceDatabasesProvider).readers();
  if (readers.isEmpty) return null;
  final catalogue = ref.watch(institutionCatalogueProvider);
  final first = [for (final i in catalogue) ?readers[i.id]].firstOrNull;
  if (first == null) return null;
  return ReadElsewhere(first, [
    for (final i in catalogue)
      if (readers[i.id]?.id == first.id) i,
  ]);
});

/// [institutions] are read in [space], not in the open one.
@immutable
class ReadElsewhere {
  const ReadElsewhere(this.space, this.institutions);

  final Space space;
  final List<Institution> institutions;
}

/// The last time every message was read, if ever.
final lastReadProvider = FutureProvider<LastRead?>(
  (ref) async => LastRead.fromJson(
    await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(ReadAgainController.settingsKey),
  ),
);

/// The card on Home after messages were read again on their own and
/// something changed, until it is closed.
final readAgainNoticeProvider = FutureProvider<ReadAgainNotice?>(
  (ref) async => ReadAgainNotice.fromJson(
    await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(ReadAgainController.noticeKey),
  ),
);

/// Closes the card on Home.
Future<void> closeReadAgainNotice(WidgetRef ref) async {
  await ref
      .read(appSettingsRepositoryProvider)
      .writeJson(ReadAgainController.noticeKey, const {});
  ref.invalidate(readAgainNoticeProvider);
}
