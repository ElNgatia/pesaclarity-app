import 'dart:async';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/io_client.dart';

import '../../../config/server_config.dart';
import '../../../core/network/connection_errors.dart';
import '../../../core/network/pinned_http_client.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/share_repository.dart';
import '../../../data/sync/group_sync.dart';
import '../../../data/sync/group_sync_client.dart';
import '../../../data/sync/group_sync_store.dart';
import '../../../domain/sharing/share_model.dart';
import '../../spaces/application/spaces_providers.dart';
import 'share_providers.dart';

/// Whether this build shows group sync at all (`--dart-define=GROUP_SYNC=
/// true`). Off by default until licences (0032) and hosting are ready.
final groupSyncFlagProvider = Provider<bool>((ref) => groupSyncEnabled);

/// The owner's Premium licence (decision 0032).
class PremiumLicence {
  const PremiumLicence.none() : active = false, token = null;
  const PremiumLicence.active(String this.token) : active = true;

  final bool active;

  /// What the sync server checks when the owner makes the space, and when
  /// the space is renewed. It goes to the sync server and nowhere else:
  /// the app never shows, logs or saves it.
  final String? token;
}

/// Licences are not issued yet, so nobody has Premium. A test build with
/// sync on carries one in `--dart-define=GROUP_SYNC_LICENCE=pclic.1.…`,
/// minted with the server's `ngome-licence-key`.
const _licence = String.fromEnvironment('GROUP_SYNC_LICENCE');

/// Without a licence, a test build can still pretend to a test server that
/// asks for none, with `--dart-define=GROUP_SYNC_DEV_PREMIUM=true`. The
/// real server refuses it.
const _devPremium = bool.fromEnvironment('GROUP_SYNC_DEV_PREMIUM');

/// The licence a build holds: none unless sync is on in it, then
/// [licence] when it carries one, else the pretend one with [devPremium].
PremiumLicence premiumLicenceOf({
  required bool syncEnabled,
  required String licence,
  required bool devPremium,
}) {
  if (!syncEnabled) return const PremiumLicence.none();
  final token = licence.trim();
  if (token.isNotEmpty) return PremiumLicence.active(token);
  return devPremium
      ? const PremiumLicence.active('dev')
      : const PremiumLicence.none();
}

final premiumLicenceProvider = Provider<PremiumLicence>(
  (ref) => premiumLicenceOf(
    syncEnabled: groupSyncEnabled,
    licence: _licence,
    devPremium: _devPremium,
  ),
);

/// The sync server: `GROUP_SYNC_URL`, else the app's own server.
final groupSyncServerProvider = Provider<Uri?>(
  (ref) =>
      parseServerBaseUrl(const String.fromEnvironment('GROUP_SYNC_URL')) ??
      ref.watch(serverBaseUrlProvider),
);

/// Whether [server] is the app's own backend ([own]), which sign-in and
/// the vault talk to as well.
bool isOwnServer(Uri server, Uri? own) =>
    own != null &&
    server.scheme == own.scheme &&
    server.host == own.host &&
    server.port == own.port;

typedef GroupSyncClientFactory = GroupSyncClient Function(
  Uri server,
  String space,
  List<int> seed,
);

/// Sync with our own backend goes through the pinned client, as sign-in
/// and the vault do. A server named with `GROUP_SYNC_URL` is somebody's
/// test server, with certificates we do not choose: the plain client.
final groupSyncClientFactoryProvider = Provider<GroupSyncClientFactory>((ref) {
  final own = ref.watch(serverBaseUrlProvider);
  final clients = ref.watch(httpClientFactoryProvider);
  return (server, space, seed) => GroupSyncClient(
    server: server,
    space: space,
    seed: seed,
    httpClient: isOwnServer(server, own) ? IOClient(clients.create()) : null,
  );
});

/// How long to wait before each new try after a passing problem (no
/// connection, the server busy).
final groupSyncBackoffProvider = Provider<List<Duration>>(
  (ref) => const [
    Duration(seconds: 2),
    Duration(seconds: 8),
    Duration(seconds: 30),
  ],
);

enum GroupSyncPhase {
  /// Not shared, or the build has sync switched off.
  hidden,

  /// The owner has not turned it on.
  off,
  syncing,
  upToDate,
  offline,

  /// A real problem, said in red.
  error,

  /// The owner's Premium ended: changes come in, none go out.
  receivingOnly,

  /// A member whose owner has not added them on the server yet.
  waitingToBeAdded,
}

/// What Share this space shows about sync.
class GroupSyncView {
  const GroupSyncView({
    required this.phase,
    this.owner = false,
    this.ownerName,
    this.lastSyncAt,
    this.toSend = 0,
    this.problem,
    this.missed = false,
  });

  static const hidden = GroupSyncView(phase: GroupSyncPhase.hidden);

  final GroupSyncPhase phase;

  /// Only the owner can turn sync on or off.
  final bool owner;
  final String? ownerName;
  final DateTime? lastSyncAt;

  /// Changes made on this phone that have not gone to everyone.
  final int toSend;
  final String? problem;

  /// The server dropped updates for this phone while it was away (decision
  /// 0038), until the person says they have seen it.
  final bool missed;

  bool get on => switch (phase) {
    GroupSyncPhase.hidden ||
    GroupSyncPhase.off ||
    GroupSyncPhase.waitingToBeAdded => false,
    _ => true,
  };
}

enum TurnOnResult {
  on,
  needsPremium,

  /// The owner's Premium syncs as many spaces as the server allows
  /// (`too_many_spaces`, decision 0038): sync stays off, as without
  /// Premium.
  tooManySpaces,
  failed,
}

/// Problems that pass by themselves: tried again with backoff. The server
/// out of reach is one, as everywhere in the app (a certificate the pinned
/// client refuses included: a captive portal, say), and so is a body the
/// server gave up waiting for on a slow connection (408).
bool _passing(Object e) =>
    isConnectionError(e) ||
    (e is GroupSyncException &&
        (e.status >= 500 || e.status == 408 || e.code == 'rate_limited'));

/// The problems shown as waiting for a connection, not as an error.
const _waitingCodes = {'offline', 'rate_limited', 'too_slow', 'busy'};

String _codeOf(Object e) => switch (e) {
  GroupSyncException(:final code) => code,
  _ when isConnectionError(e) => 'offline',
  _ => 'unknown',
};

/// Group sync for the open space: the owner's switch, the status line,
/// and a sync now, kept in the space's encrypted database.
class GroupSyncController extends AsyncNotifier<GroupSyncView> {
  Future<void>? _running;
  bool _syncing = false;

  ShareRepository? get _repo => ref.read(shareRepositoryProvider);
  AppSettingsRepository get _settings =>
      ref.read(appSettingsRepositoryProvider);

  @override
  Future<GroupSyncView> build() async {
    if (!ref.watch(groupSyncFlagProvider)) return GroupSyncView.hidden;
    final repo = ref.watch(shareRepositoryProvider);
    ref.watch(appSettingsRepositoryProvider);
    if (repo == null) return GroupSyncView.hidden;
    return _view();
  }

  Future<GroupSyncView> _view() async {
    final repo = _repo;
    final s = await repo?.state();
    if (repo == null || s == null) return GroupSyncView.hidden;
    final members = await repo.members();
    final me = members[s.myMemberId];
    final owner = me?.role == ShareRole.owner;
    final ownerName = members.values
        .where((m) => m.role == ShareRole.owner)
        .firstOrNull
        ?.name
        .split(' ')
        .first;
    final settings = await GroupSyncSettings.read(_settings);
    final last = settings.lastSyncAt == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(settings.lastSyncAt!);
    final toSend = await _toSend(repo, s.myMemberId);
    final GroupSyncPhase phase;
    if (_syncing) {
      phase = GroupSyncPhase.syncing;
    } else if (settings.problem == 'not_member' && !owner) {
      phase = GroupSyncPhase.waitingToBeAdded;
    } else if (!settings.on) {
      phase = GroupSyncPhase.off;
    } else if (_waitingCodes.contains(settings.problem)) {
      phase = GroupSyncPhase.offline;
    } else if (settings.problem != null) {
      phase = GroupSyncPhase.error;
    } else if (settings.readOnly) {
      phase = GroupSyncPhase.receivingOnly;
    } else {
      phase = GroupSyncPhase.upToDate;
    }
    return GroupSyncView(
      phase: phase,
      owner: owner,
      ownerName: ownerName,
      lastSyncAt: last,
      toSend: toSend,
      problem: settings.problem,
      missed: settings.missed,
    );
  }

  /// This member's own changes the slowest other member has not had.
  Future<int> _toSend(ShareRepository repo, String myId) async {
    final db = ref.read(appDatabaseProvider);
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS n FROM share_changes WHERE author = ? AND '
          'from_file IS NULL AND seq > (SELECT COALESCE(MIN(sent_up_to), 0) '
          'FROM share_peers WHERE member_id != ?)',
          variables: [Variable.withString(myId), Variable.withString(myId)],
        )
        .getSingle();
    return row.read<int>('n');
  }

  Future<void> _refresh() async {
    state = AsyncData(await _view());
  }

  /// A client for the open space, to be closed after use; null when the
  /// build names no server.
  GroupSyncClient? _client(String space, List<int> seed) {
    final server = ref.read(groupSyncServerProvider);
    if (server == null) return null;
    return ref.read(groupSyncClientFactoryProvider)(server, space, seed);
  }

  /// The owner turns sync on: needs Premium. Members cannot.
  Future<TurnOnResult> turnOn() async {
    final view = await future;
    if (!view.owner) return TurnOnResult.failed;
    final licence = ref.read(premiumLicenceProvider);
    if (!licence.active) return TurnOnResult.needsPremium;
    final repo = _repo!;
    final s = (await repo.state())!;
    final client = _client(s.spaceShareId, s.seed);
    if (client == null) return TurnOnResult.failed;
    final settings = await GroupSyncSettings.read(_settings);
    try {
      await client.createSpace(licence.token!);
    } on GroupSyncException catch (e) {
      if (e.licenceProblem) return TurnOnResult.needsPremium;
      if (e.code == 'too_many_spaces') return TurnOnResult.tooManySpaces;
      if (e.code != 'exists') {
        await settings.copyWith(on: true, problem: e.code).write(_settings);
        await _refresh();
        return TurnOnResult.on;
      }
    } catch (e) {
      // No connection: on, and it starts once online.
      await settings.copyWith(on: true, problem: _codeOf(e)).write(_settings);
      await _refresh();
      return TurnOnResult.on;
    } finally {
      client.close();
    }
    await settings.copyWith(on: true, clearProblem: true).write(_settings);
    await sync();
    return TurnOnResult.on;
  }

  /// The owner turns sync off: the server forgets the space, and every
  /// phone keeps its copy. Members cannot.
  Future<void> turnOff() async {
    final view = await future;
    if (!view.owner) return;
    final repo = _repo!;
    final s = (await repo.state())!;
    final client = _client(s.spaceShareId, s.seed);
    if (client != null) {
      try {
        await client.deleteSpace();
      } catch (_) {
        // Offline: members are refused once the space is gone anyway.
      } finally {
        client.close();
      }
    }
    await SettingsSyncCursorStore(_settings).clear(s.spaceShareId);
    await const GroupSyncSettings().write(_settings);
    await _refresh();
  }

  /// The person has read that updates were dropped ([GroupSyncView.missed]).
  Future<void> dismissMissed() async {
    final settings = await GroupSyncSettings.read(_settings);
    await settings.copyWith(missed: false).write(_settings);
    await _refresh();
  }

  /// Owner: sends [memberId] everything in the space again, at once, for
  /// when the server dropped updates their phone never pulled.
  Future<void> sendEverythingAgain(String memberId) async {
    await _repo!.sendEverythingAgain(memberId);
    await _refresh();
    unawaited(sync());
  }

  /// Syncs now (on open, on resume, on pull-to-refresh), trying again with
  /// backoff when the connection or server is briefly away.
  Future<void> sync() {
    return _running ??= _syncNow().whenComplete(() => _running = null);
  }

  Future<void> _syncNow() async {
    await future;
    // Fresh from the database: the switch may have just changed.
    final view = await _view();
    if (view.phase == GroupSyncPhase.hidden) return;
    if (view.owner && !view.on) return;
    final repo = _repo!;
    final s = (await repo.state())!;
    final client = _client(s.spaceShareId, s.seed);
    if (client == null) return;
    final sync = GroupSync(
      repo,
      client,
      SettingsSyncCursorStore(_settings),
      nowMillis: () => ref.read(clockProvider)().millisecondsSinceEpoch,
    );
    // The owner's phone renews a space whose licence has run out.
    final licence = view.owner ? ref.read(premiumLicenceProvider).token : null;
    _syncing = true;
    await _refresh();
    final delays = ref.read(groupSyncBackoffProvider);
    var settings = await GroupSyncSettings.read(_settings);
    try {
      for (var attempt = 0; ; attempt++) {
        Object failure;
        try {
          final r = await sync.syncOnce(
            spaceName: ref.read(activeSpaceProvider).name,
            licence: licence,
          );
          // What came in shows, whatever became of the rest.
          if (r.received > 0) ref.invalidate(shareOverviewProvider);
          if (r.missed) settings = settings.copyWith(missed: true);
          final failed = r.failure;
          if (failed == null) {
            settings = settings.copyWith(
              on: true,
              lastSyncAt: ref.read(clockProvider)().millisecondsSinceEpoch,
              clearProblem: true,
              readOnly: r.readOnly,
            );
            break;
          }
          failure = failed;
        } catch (e) {
          failure = e;
        }
        if (failure is GroupSyncException && !view.owner) {
          if (failure.code == 'not_found') {
            // The owner has not turned it on, or turned it off.
            await SettingsSyncCursorStore(_settings).clear(s.spaceShareId);
            settings = const GroupSyncSettings();
            break;
          }
          if (failure.code == 'not_member') {
            settings = settings.copyWith(on: false, problem: failure.code);
            break;
          }
        }
        if (_passing(failure) && attempt < delays.length) {
          await Future<void>.delayed(delays[attempt]);
          continue;
        }
        settings = settings.copyWith(problem: _codeOf(failure));
        break;
      }
      await settings.write(_settings);
    } finally {
      client.close();
      _syncing = false;
      await _refresh();
    }
  }
}

final groupSyncProvider =
    AsyncNotifierProvider<GroupSyncController, GroupSyncView>(
      GroupSyncController.new,
    );
