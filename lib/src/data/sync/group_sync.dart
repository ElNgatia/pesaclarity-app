import '../../core/share/share_codec.dart';
import '../../core/share/sync_batch.dart';
import '../../domain/sharing/share_merge.dart';
import '../../domain/sharing/share_model.dart';
import '../database/app_database.dart';
import '../repositories/share_repository.dart';
import 'group_sync_client.dart';

/// A file from a pull that could not be opened yet, kept to try again once
/// this phone has caught up (see [ShareRefused.mayOpenLater]).
class WaitingFile {
  const WaitingFile({
    required this.id,
    required this.from,
    required this.since,
    required this.file,
  });

  /// The batch's id on the server.
  final String id;

  /// Who sent it: their key, as the server names them.
  final String from;

  /// When this phone first kept it, in milliseconds.
  final int since;

  /// The batch, sealed as it came. One kept by an older version is the
  /// `.pcshare` file it took out of the batch (format 1, decision 0037).
  final List<int> file;
}

/// Where a space's place in sync is kept between syncs: its pull cursor,
/// and the files that are still waiting.
abstract interface class SyncCursorStore {
  /// The cursor of the last pull, or 0 before the first. It is the
  /// server's number: only ever handed back, never counted with.
  Future<int> read(String space);
  Future<void> write(String space, int cursor);

  Future<List<WaitingFile>> waiting(String space);
  Future<void> keepWaiting(String space, List<WaitingFile> files);
}

class MemorySyncCursorStore implements SyncCursorStore {
  final _cursors = <String, int>{};
  final _waiting = <String, List<WaitingFile>>{};

  @override
  Future<int> read(String space) async => _cursors[space] ?? 0;

  @override
  Future<void> write(String space, int cursor) async =>
      _cursors[space] = cursor;

  @override
  Future<List<WaitingFile>> waiting(String space) async => [
    ...?_waiting[space],
  ];

  @override
  Future<void> keepWaiting(String space, List<WaitingFile> files) async =>
      _waiting[space] = [...files];
}

/// What one sync did.
class SyncResult {
  const SyncResult({
    required this.sent,
    required this.received,
    this.readOnly = false,
    this.waiting = 0,
    this.missed = false,
    this.failure,
  });

  final int sent;
  final int received;

  /// The owner's licence has run out: updates came in, none went out.
  final bool readOnly;

  /// The server dropped updates for this member that this phone never
  /// pulled ([SyncPull.missed]).
  final bool missed;

  /// Files kept because they cannot be opened yet.
  final int waiting;

  /// The first thing that went wrong, when something did: what the server
  /// answered ([GroupSyncException]), a lost connection, or a problem on
  /// this phone. Whatever could still be done was done.
  final Object? failure;
}

/// What became of one file from a pull.
enum _Taken {
  applied,

  /// Nothing to do with it, now or later: applied before, or refused for
  /// good.
  passed,
  waiting,
}

/// One sync as it goes.
class _Run {
  int sent = 0;
  int received = 0;
  int waiting = 0;
  bool readOnly = false;
  bool missed = false;
  Object? failure;

  /// Notes [e], and says whether to stop: nothing else would get through
  /// either with no connection, the server turning this phone away, or
  /// the server asking it to slow down. Anything else is about the one
  /// request, and the rest of the sync goes on.
  bool failed(Object e) {
    failure ??= e;
    return e is! GroupSyncException ||
        e.status == 401 ||
        e.status == 404 ||
        e.status == 429 ||
        e.removed;
  }

  SyncResult get result => SyncResult(
    sent: sent,
    received: received,
    readOnly: readOnly,
    waiting: waiting,
    missed: missed,
    failure: failure,
  );
}

/// Moves a shared space's `.pcshare` updates through the sync server
/// instead of by hand (decision 0033). It uses the same files, the same
/// keys and the same merge as file sharing: each update is still sealed to
/// one member, and the server only relays it. Each file goes sealed whole
/// in a batch (decision 0037), so the server sees neither its length nor
/// its header.
class GroupSync {
  /// [openBatch] opens each batch with one member's key; a test passes one
  /// that counts the keys tried.
  GroupSync(
    this._repo,
    this._client,
    this._store, {
    int Function()? nowMillis,
    this._openBatch = openSyncBatch,
  }) : _now = nowMillis ?? (() => DateTime.now().millisecondsSinceEpoch);

  /// How long a file that cannot be opened yet is kept to try again.
  static const waitFor = Duration(days: 30);

  /// The most kept waiting from one sender, so that nobody can fill the
  /// phone, and from all of them together, since the sender is whoever
  /// the server names and a server can name any number. Past either,
  /// files that cannot be opened are passed over. Sizes are the batches'
  /// as they came, a size step each.
  static const waitingFilesPerSender = 16;
  static const waitingBytesPerSender = 512 * 1024;
  static const waitingFilesPerSpace = 64;
  static const waitingBytesPerSpace = 2 * 1024 * 1024;

  final ShareRepository _repo;
  final GroupSyncClient _client;
  final SyncCursorStore _store;
  final int Function() _now;
  final SyncBatchOpener _openBatch;
  final _codec = ShareCodec();

  /// Owner: lets every current member sync, and stops removed ones.
  ///
  /// Returns whether a new member has to wait: the space is read-only, and
  /// takes nobody new until the licence is renewed. Members who are there
  /// already, and removals, go through all the same.
  Future<bool> updateMembers() async {
    var waits = false;
    final members = (await _repo.members()).values;
    // The signing keys members who are still in the space hold. A removed
    // record that names one of them (a join request could copy another
    // member's key, before the invite refused it) takes nobody off.
    final held = {
      for (final m in members)
        if (!m.removed && m.signKey != null) GroupSyncClient.keyOf(m.signKey!),
    };
    for (final m in members) {
      final key = m.signKey;
      if (key == null) continue;
      if (m.removed) {
        if (!held.contains(GroupSyncClient.keyOf(key))) {
          await _client.removeMember(key);
        }
        continue;
      }
      try {
        await _client.addMember(key);
      } on GroupSyncException catch (e) {
        if (!e.readOnly) rethrow;
        waits = true;
      }
    }
    return waits;
  }

  /// One whole sync: the owner's member list, then what is waiting on the
  /// server, then what each member has not had.
  ///
  /// What is waiting comes in first, so that a new member, a changed role
  /// or a replaced key is known before anything is sealed and sent. The
  /// steps do not stand or fall together: a push the server refuses does
  /// not undo the pull, and a refused member does not stop either. The
  /// first problem is in [SyncResult.failure].
  ///
  /// With [licence], the owner's, a space that has gone read-only because
  /// the licence the server holds ran out is renewed, once, and what
  /// waited then goes out.
  Future<SyncResult> syncOnce({
    required String spaceName,
    String? licence,
  }) async {
    final s = await _repo.state();
    if (s == null) throw StateError('This space is not shared');
    // Logged whatever this sync gets done, so that what is still to go
    // can be counted.
    await _repo.recordLocalChanges();
    final run = _Run();
    final owner =
        (await _repo.members())[s.myMemberId]?.role == ShareRole.owner;

    var newMemberWaits = false;
    if (owner) {
      try {
        newMemberWaits = await updateMembers();
        run.readOnly = newMemberWaits;
      } catch (e) {
        if (run.failed(e)) return run.result;
      }
    }

    try {
      await _pull(s.spaceShareId, run);
    } catch (e) {
      if (run.failed(e)) return run.result;
    }

    Future<void> send() async {
      if (run.readOnly) return;
      try {
        await _push(s, spaceName, run);
      } catch (e) {
        run.failed(e);
      }
    }

    await send();
    // The owner's phone renews a space whose licence has run out, once:
    // whoever was refused is let in, and what waited goes out.
    if (run.readOnly &&
        owner &&
        licence != null &&
        await _renew(licence, run)) {
      run.readOnly = false;
      if (newMemberWaits) {
        try {
          await updateMembers();
        } catch (e) {
          if (run.failed(e)) return run.result;
        }
      }
      await send();
    }
    return run.result;
  }

  /// Whether the server took [licence] for the space.
  Future<bool> _renew(String licence, _Run run) async {
    try {
      await _client.renewLicence(licence);
      return true;
    } on GroupSyncException catch (e) {
      // This licence has run out too, or is not one: receiving only.
      if (!e.licenceProblem) run.failed(e);
      return false;
    } catch (e) {
      run.failed(e);
      return false;
    }
  }

  /// Applies what is waiting on the server for this member.
  ///
  /// One file never holds up the rest. A file that will never open here
  /// (not a batch or an update file, changed, for someone else, under an
  /// older key this phone never had, or from someone since removed) is
  /// passed over.
  /// A file that may open later is kept, and tried again after everything
  /// else: what it waits for (the Owner's file with the new member, role
  /// or key) can only be further on, never before it. The cursor moves on
  /// either way, so the server is never asked for the same files twice.
  Future<void> _pull(String space, _Run run) async {
    final kept = [...await _store.waiting(space)];
    run.waiting = kept.length;
    var cursor = await _store.read(space);
    for (;;) {
      final pull = await _client.pull(cursor);
      run.readOnly = run.readOnly || pull.readOnly;
      run.missed = run.missed || pull.missed;
      var keptMore = false;
      for (final b in pull.batches) {
        switch (await _takeBatch(b.data, b.from, run)) {
          case _Taken.applied:
            run.received++;
          case _Taken.waiting:
            if (kept.every((w) => w.id != b.id) &&
                _room(kept, b.from, b.data)) {
              kept.add(
                WaitingFile(
                  id: b.id,
                  from: b.from,
                  since: _now(),
                  file: b.data,
                ),
              );
              keptMore = true;
              run.waiting = kept.length;
            }
          case _Taken.passed:
            break;
        }
      }
      // Saved before the cursor moves past them.
      if (keptMore) await _store.keepWaiting(space, kept);
      await _store.write(space, pull.next);
      if (!pull.more || pull.next == cursor) break;
      cursor = pull.next;
    }
    await _tryWaiting(space, kept, run);
  }

  /// Opens [batch], which the server says the member with signing key
  /// [from] sent, and takes the file inside.
  Future<_Taken> _takeBatch(List<int> batch, String from, _Run run) async {
    final List<int> file;
    try {
      file = await _unseal(batch, from);
    } on ShareRefused catch (e) {
      return e.mayOpenLater ? _Taken.waiting : _Taken.passed;
    } catch (e) {
      run.failure ??= e;
      return _Taken.waiting;
    }
    return _take(file, run);
  }

  /// The `.pcshare` file in [batch], from the member with signing key
  /// [from] (decision 0037).
  ///
  /// Only that member's key is tried: each member's record holds their
  /// signing key beside their X25519 key, removed members' too. With no
  /// member of that signing key here, the Owner's key is tried while this
  /// phone does not have the Owner's signing key (an invite brings only
  /// their X25519 key, and their first file the rest). If that does not
  /// open either, the sender may be new here: the batch may open later.
  /// The server could name someone else; then the batch does not open, as
  /// if the server had dropped it, and it cannot open as another's.
  Future<List<int>> _unseal(List<int> batch, String from) async {
    if (!isSyncBatch(batch)) throw const ShareRefused.unreadable();
    final s = await _repo.state();
    if (s == null) throw StateError('This space is not shared');
    final members = (await _repo.members()).values;
    final named = [
      for (final m in members)
        if (m.signKey case final key? when GroupSyncClient.keyOf(key) == from)
          m,
    ];
    final tried = named.isNotEmpty
        ? named
        : members.where((m) => m.id == s.ownerId && m.signKey == null);
    final mine = await ShareKeyPair.fromSeed(s.seed);
    for (final m in tried) {
      final key = m.publicKey;
      if (m.id == s.myMemberId || key == null) continue;
      final file = await _openBatch(
        batch,
        space: s.spaceShareId,
        me: mine,
        theirPublic: key,
      );
      if (file == null) continue;
      // The file inside has to be from the member whose key opened it.
      try {
        if (_codec.readHeader(file).from == m.id) return file;
      } on ShareFileException {
        // Not an update file: refused below.
      }
      throw const ShareRefused.unreadable();
    }
    throw named.isEmpty
        ? const ShareRefused.notMember(mayOpenLater: true)
        : const ShareRefused.unreadable();
  }

  /// Opens and applies [file], unless it was applied before.
  Future<_Taken> _take(List<int> file, _Run run) async {
    try {
      if (await _repo.hasApplied(file)) return _Taken.passed;
      await _repo.apply(file);
      return _Taken.applied;
    } on ShareRefused catch (e) {
      return e.mayOpenLater ? _Taken.waiting : _Taken.passed;
    } catch (e) {
      // Something went wrong on this phone, not with the file: said once
      // the rest is done, and the file is tried again next time.
      run.failure ??= e;
      return _Taken.waiting;
    }
  }

  bool _room(List<WaitingFile> kept, String from, List<int> file) {
    var files = 0;
    var bytes = file.length;
    var allBytes = file.length;
    for (final w in kept) {
      allBytes += w.file.length;
      if (w.from != from) continue;
      files++;
      bytes += w.file.length;
    }
    return files < waitingFilesPerSender &&
        bytes <= waitingBytesPerSender &&
        kept.length < waitingFilesPerSpace &&
        allBytes <= waitingBytesPerSpace;
  }

  /// Tries the kept files again, for as long as one more opens: what came
  /// in since may be what they waited for. Those kept longer than
  /// [waitFor] are given up.
  Future<void> _tryWaiting(
    String space,
    List<WaitingFile> kept,
    _Run run,
  ) async {
    if (kept.isEmpty) return;
    final before = kept.length;
    for (var opened = true; opened && kept.isNotEmpty;) {
      opened = false;
      for (final w in [...kept]) {
        // One kept by an older version is the file out of its batch.
        final taken = isSyncBatch(w.file)
            ? await _takeBatch(w.file, w.from, run)
            : await _take(w.file, run);
        if (taken == _Taken.waiting) continue;
        kept.remove(w);
        if (taken == _Taken.applied) {
          run.received++;
          opened = true;
        }
      }
    }
    final now = _now();
    kept.removeWhere((w) => now - w.since > waitFor.inMilliseconds);
    run.waiting = kept.length;
    if (kept.length != before) await _store.keepWaiting(space, kept);
  }

  /// Sends each member what they have not had. A Viewer sends nothing.
  Future<void> _push(ShareStateRow s, String spaceName, _Run run) async {
    final members = await _repo.members();
    final me = members[s.myMemberId];
    if (me == null || me.removed || !me.role.canSend) return;
    final mine = await ShareKeyPair.fromSeed(s.seed);
    for (final m in members.values) {
      if (m.id == s.myMemberId ||
          m.removed ||
          m.signKey == null ||
          m.publicKey == null) {
        continue;
      }
      final out = await _repo.buildUpdate(m.id, spaceName: spaceName);
      // Nothing in the log since the last update to them.
      final sentUpTo = (await _repo.peers())
          .where((p) => p.memberId == m.id)
          .firstOrNull
          ?.sentUpTo;
      if (sentUpTo != null && out.upTo == sentUpTo) continue;
      try {
        await _client.push(
          _client.newBatchId(),
          await _seal(s.spaceShareId, mine, m, out.bytes),
          toSignKey: m.signKey!,
        );
      } on ArgumentError catch (e) {
        // Their key is not one a batch can be sealed to: the others still
        // get theirs.
        run.failure ??= e;
        continue;
      } on GroupSyncException catch (e) {
        if (e.readOnly) {
          run.readOnly = true;
          return;
        }
        // The space is full on the server: nothing more goes until the
        // others have pulled what waits for them.
        if (e.storageFull) {
          run.failed(e);
          return;
        }
        // The server does not know them yet, or no longer does. Their
        // update waits here until this phone's list and the server's
        // agree again; the others get theirs.
        if (e.code == 'bad_recipient') continue;
        // About this update alone (too big, say): the others still go.
        if (!run.failed(e) && e.status < 500 && e.status != 408) continue;
        return;
      }
      await _repo.markSent(out);
      run.sent++;
    }
  }

  /// [file] sealed whole for [to] (decision 0037).
  Future<List<int>> _seal(
    String space,
    ShareKeyPair mine,
    ShareMember to,
    List<int> file,
  ) {
    // What the server would say of anything past the largest size step.
    if (file.length > largestSyncFile) {
      throw const GroupSyncException(413, 'too_large');
    }
    return sealSyncBatch(
      file,
      space: space,
      me: mine,
      theirPublic: to.publicKey!,
    );
  }
}
