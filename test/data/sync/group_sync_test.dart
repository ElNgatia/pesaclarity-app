import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/sync/group_sync.dart';
import 'package:pesaclarity/src/data/sync/group_sync_client.dart';
import 'package:pesaclarity/src/data/sync/group_sync_store.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../helpers/fake_sync_server.dart';
import '../../helpers/share_phones.dart';

/// One phone's sync with [FakeSyncServer].
class _Synced {
  _Synced(this.sync, this.client, this.store, this.key);

  final GroupSync sync;
  final GroupSyncClient client;
  final SyncCursorStore store;

  /// This phone's key on the server.
  final String key;

  Future<SyncResult> once({String? licence}) =>
      sync.syncOnce(spaceName: 'Home at Kilimani', licence: licence);
}

/// [p] syncing through [server], which already has it as a member.
Future<_Synced> _join(
  Phone p,
  FakeSyncServer server, {
  SyncCursorStore? store,
}) async {
  final s = (await p.repo.state())!;
  final client = GroupSyncClient(
    server: Uri.parse('https://sync.example.test'),
    space: s.spaceShareId,
    seed: s.seed,
    httpClient: server.client,
    nowMillis: () => p.now,
  );
  final key = await client.myKey();
  server.members.add(key);
  final cursors = store ?? MemorySyncCursorStore();
  return _Synced(
    GroupSync(p.repo, client, cursors, nowMillis: () => p.now),
    client,
    cursors,
    key,
  );
}

Future<(GroupSync, GroupSyncClient)> _sync(
  Phone p,
  FakeSyncServer server,
) async {
  final joined = await _join(p, server);
  return (joined.sync, joined.client);
}

/// [owner] shares with [others], then hands each the whole member list by
/// file, so that every phone has heard of every other.
Future<void> _shareAll(Phone owner, Map<Phone, ShareRole> others) async {
  await share(owner, others);
  for (final phone in others.keys) {
    await owner.sendTo(phone);
  }
}

TypeMatcher<GroupSyncException> _refused(int status, String code) =>
    isA<GroupSyncException>()
        .having((e) => e.status, 'status', status)
        .having((e) => e.code, 'code', code);

/// A sealed file for [to] that names a sender nobody has heard of: one
/// that may open later, with [bytes] of filling.
Future<List<int>> _fromSomeoneNew(
  Phone to,
  String file, {
  int bytes = 0,
}) async {
  final s = (await to.repo.state())!;
  final mine = (await to.repo.members())[s.myMemberId]!.publicKey!;
  final codec = ShareCodec();
  return codec.seal(
    header: ShareFileHeader(
      space: s.spaceShareId,
      file: file,
      from: 'a-member-nobody-has-heard-of',
      to: s.myMemberId,
      epoch: s.epoch,
      at: DateTime.utc(2026, 11, 22),
    ),
    spaceKey: codec.newSpaceKey(),
    mySeed: randomBytes(32),
    theirPublic: mine,
    payload: {
      'changes': <Object>[],
      'filling': base64.encode(randomBytes(bytes)),
    },
  );
}

void main() {
  test('padding keeps the file and lands on a size step', () {
    final file = List<int>.generate(1500, (i) => i % 251);
    final padded = padForSync(file);
    expect(padded.length, 2048);
    expect(unpadFromSync(padded), file);
    expect(padForSync(const [1]).length, 1024);
    expect(() => padForSync(List.filled(1 << 20, 0)), throwsArgumentError);
  });

  test(
    'two members sync through the server, which sees only sealed files',
    () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      final (mine, _) = await _sync(me, server);
      final (janes, _) = await _sync(jane, server);

      final cash = await me.account('Cash box');
      await me.spend(cash, 'KPLC tokens', 1000);
      final first = await mine.syncOnce(spaceName: 'Home at Kilimani');
      expect(first.sent, 1);
      // Nothing new: nothing sent again.
      expect((await mine.syncOnce(spaceName: 'Home at Kilimani')).sent, 0);

      // Only ciphertext reached the server.
      final raw = utf8.decode(
        unpadFromSync(
          base64Url.decode(
            base64Url.normalize(server.batches.single['data']! as String),
          ),
        ),
        allowMalformed: true,
      );
      expect(raw, isNot(contains('KPLC')));

      final got = await janes.syncOnce(spaceName: 'Home at Kilimani');
      expect(got.received, 1);
      expect(await jane.payees(), ['KPLC tokens']);

      jane.now += const Duration(hours: 1).inMilliseconds;
      final janeCash = (await jane.db.select(jane.db.accounts).getSingle()).id;
      await jane.spend(janeCash, 'Naivas', 2340);
      await janes.syncOnce(spaceName: 'Home at Kilimani');
      await mine.syncOnce(spaceName: 'Home at Kilimani');
      expect(await me.payees(), ['KPLC tokens', 'Naivas']);
    },
  );

  test('a read-only space still brings updates in', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await share(me, {jane: ShareRole.member});
    final server = FakeSyncServer();
    final (mine, _) = await _sync(me, server);
    final (janes, _) = await _sync(jane, server);
    await me.spend(await me.account('Cash box'), 'Rent', 25000);
    await mine.syncOnce(spaceName: 'Home at Kilimani');

    server.readOnly = true;
    jane.now += 1000;
    await jane.spend(await jane.account('Jane cash'), 'Mama Mboga', 450);
    final r = await janes.syncOnce(spaceName: 'Home at Kilimani');
    expect(r.readOnly, isTrue);
    expect(r.sent, 0);
    expect(r.received, 1);
  });

  test('a change synced before its sender hears of a removal reaches the '
      "owner, and the removed member's own file is passed over", () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final brian = Phone('Brian');
    await me.account('Cash box');
    await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
    final server = FakeSyncServer();
    final mine = await _join(me, server);
    final janes = await _join(jane, server);
    final brians = await _join(brian, server);

    // The owner removes Brian, which replaces the key on the owner's
    // phone. Nobody else hears before its next sync: Jane syncs a purchase
    // first, and so does Brian, both under the key from before.
    me.now += 1000;
    await me.repo.remove(await brian.id);
    jane.now += 2000;
    final janeCash = (await jane.db.select(jane.db.accounts).getSingle()).id;
    await jane.spend(janeCash, 'Naivas', 2340);
    expect((await janes.once()).sent, 2);
    expect((await jane.repo.state())!.epoch, 0);
    brian.now += 3000;
    final brianCash = (await brian.db.select(brian.db.accounts).getSingle()).id;
    await brian.spend(brianCash, 'Sneaky', 1);
    expect((await brians.once()).sent, 2);

    final got = await mine.once();
    expect(got.failure, isNull);
    expect(got.received, 1);
    expect(got.waiting, 0);
    expect(await me.payees(), ['Naivas']);
    expect(server.members, isNot(contains(brians.key)));

    // The owner's file then brings Jane's phone the new key.
    expect((await janes.once()).failure, isNull);
    expect((await jane.repo.state())!.epoch, 1);
    expect((await jane.repo.members())[await brian.id]!.removed, isTrue);
  });

  test('a file under a key from before a removal comes in late, from a '
      'member who is still in the space', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final brian = Phone('Brian');
    final otieno = Phone('Otieno');
    await _shareAll(me, {
      jane: ShareRole.member,
      brian: ShareRole.member,
      otieno: ShareRole.member,
    });
    final server = FakeSyncServer();
    final mine = await _join(me, server);
    final janes = await _join(jane, server);
    final brians = await _join(brian, server);
    await _join(otieno, server);

    // Brian seals an update under the first key...
    await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
    final old = await brian.repo.buildUpdate(
      await jane.id,
      spaceName: 'Home at Kilimani',
    );
    // ...and it reaches the server after the owner has removed Otieno
    // and Jane has the new key.
    me.now += 1000;
    await me.repo.remove(await otieno.id);
    await mine.once();
    expect((await janes.once()).received, 1);
    expect((await jane.repo.state())!.epoch, 1);
    server.put(brians.key, padForSync(old.bytes), to: janes.key);

    final r = await janes.once();
    expect(r.failure, isNull);
    expect(r.received, 1);
    expect(r.waiting, 0);
    expect(await jane.payees(), ['Naivas']);
  });

  test('a removed member is refused by the server', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await share(me, {jane: ShareRole.member});
    final server = FakeSyncServer();
    final (_, janeClient) = await _sync(jane, server);
    server.members.remove(await janeClient.myKey());
    await expectLater(
      janeClient.pull(0),
      throwsA(
        isA<GroupSyncException>().having((e) => e.removed, 'removed', isTrue),
      ),
    );
  });

  test('group sync is off by default', () {
    expect(groupSyncEnabled, isFalse);
  });

  group('a push that fails', () {
    test('does not stop the pull, in that sync or the next', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final cash = await me.account('Cash box');
      await me.spend(cash, 'Rent', 25000);
      expect((await mine.once()).sent, 1);

      // Every push from Jane's phone fails; its pulls would work.
      server.instead = (r) =>
          r.method == 'POST' && r.headers['x-pc-key'] == janes.key
          ? syncError(500, 'server_error')
          : null;
      jane.now += 1000;
      await jane.spend(await jane.account('Jane cash'), 'Mama Mboga', 450);
      final first = await janes.once();
      expect(first.failure, _refused(500, 'server_error'));
      expect(first.sent, 0);
      expect(first.received, 1);
      expect(await jane.payees(), ['Mama Mboga', 'Rent']);

      me.now += 2000;
      await me.spend(cash, 'Water', 800);
      await mine.once();
      final second = await janes.once();
      expect(second.failure, _refused(500, 'server_error'));
      expect(second.received, 1);
      expect(await jane.payees(), ['Mama Mboga', 'Rent', 'Water']);

      // Once her pushes get through again, what waited goes.
      server.instead = null;
      final third = await janes.once();
      expect(third.failure, isNull);
      expect(third.sent, 1);
      await mine.once();
      expect(await me.payees(), ['Mama Mboga', 'Rent', 'Water']);
    });

    test(
      'for a member the server no longer has, leaves the others theirs',
      () async {
        final me = Phone('Achieng');
        final jane = Phone('Jane Wairimu');
        final brian = Phone('Brian');
        final wanjiru = Phone('Wanjiru');
        await _shareAll(me, {
          brian: ShareRole.member,
          wanjiru: ShareRole.member,
          jane: ShareRole.member,
        });
        final server = FakeSyncServer();
        final mine = await _join(me, server);
        final janes = await _join(jane, server);
        final brians = await _join(brian, server);
        final wanjirus = await _join(wanjiru, server);
        // The owner's phone took Brian off the server; Jane's has not heard.
        server.members.remove(brians.key);

        await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
        final r = await janes.once();
        expect(r.failure, isNull);
        expect(r.sent, 2);
        expect(server.calls.where((c) => c == 'POST batches'), hasLength(3));
        // Brian's is not marked sent: it goes once the lists agree again.
        server.members.add(brians.key);
        expect((await janes.once()).sent, 1);

        await wanjirus.once();
        expect(await wanjiru.payees(), ['Naivas']);
        await mine.once();
        expect(await me.payees(), ['Naivas']);
      },
    );

    test('is never tried by a Viewer, who only receives', () async {
      final me = Phone('Achieng');
      final brian = Phone('Brian');
      await share(me, {brian: ShareRole.viewer});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final brians = await _join(brian, server);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();

      final r = await brians.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.sent, 0);
      expect(await brian.payees(), ['Rent']);
      expect(server.batches.where((b) => b['from'] == brians.key), isEmpty);
    });

    test(
      'an update too big for the server is refused before it is sent',
      () async {
        final me = Phone('Achieng');
        final jane = Phone('Jane Wairimu');
        await share(me, {jane: ShareRole.member});
        final server = FakeSyncServer();
        final mine = await _join(me, server);
        await expectLater(
          mine.client.push('too-big-batch-0001', List.filled(1 << 20, 0)),
          throwsA(_refused(413, 'too_large')),
        );
        expect(server.calls, isEmpty);
      },
    );
  });

  group('a file this phone refuses', () {
    test('for good is passed over, and what follows comes in', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      final s = (await jane.repo.state())!;

      // What Brian's phone could push with a client of its own. To
      // everyone: bytes that are not a padded file, padded bytes that are
      // not an update file, and an update file cut short.
      final forJane = await brian.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      );
      final forOwner = await brian.repo.buildUpdate(
        await me.id,
        spaceName: 'Home at Kilimani',
      );
      server
        ..put(brians.key, List.filled(1024, 7))
        ..put(brians.key, padForSync(List.filled(300, 7)))
        ..put(brians.key, padForSync(forJane.bytes.sublist(0, 20)))
        // To Jane: a real file with one byte changed, and one sealed to
        // the owner.
        ..put(
          brians.key,
          padForSync([...forJane.bytes]..[forJane.bytes.length - 20] ^= 1),
          to: janes.key,
        )
        ..put(brians.key, padForSync(forOwner.bytes), to: janes.key);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      // The owner's own pull meets the first three as well.
      final owners = await mine.once();
      expect(owners.failure, isNull);
      expect(owners.sent, 2);

      final tip = server.lastCursor;
      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.waiting, 0);
      expect(await jane.payees(), ['Rent']);
      // The cursor is past all of it: none is asked for again.
      expect(await janes.store.read(s.spaceShareId), tip);
      expect(await janes.store.waiting(s.spaceShareId), isEmpty);
      server.calls.clear();
      expect((await janes.once()).received, 0);
      expect(server.calls, ['GET batches?since=$tip']);
    });

    test('because its key has not come yet is kept, and opens after the '
        "owner's file, between restarts", () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      final otieno = Phone('Otieno');
      await _shareAll(me, {
        jane: ShareRole.member,
        brian: ShareRole.member,
        otieno: ShareRole.member,
      });
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final brians = await _join(brian, server);
      await _join(otieno, server);
      // Jane's phone keeps its place in its database, as the app does.
      SyncCursorStore inDatabase() =>
          SettingsSyncCursorStore(DriftAppSettingsRepository(jane.db));
      var janes = await _join(jane, server, store: inDatabase());
      final s = (await jane.repo.state())!;

      // The owner removes Otieno. Brian's phone gets the new key first
      // (by hand here), and his next update is sealed under it.
      me.now += 1000;
      await me.repo.remove(await otieno.id);
      await me.sendTo(brian);
      brian.now += 2000;
      await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
      expect((await brians.once()).sent, 2);

      // Jane's phone cannot open it yet. It keeps it and moves on.
      final tip = server.lastCursor;
      final first = await janes.once();
      expect(first.failure, isNull);
      expect(first.received, 0);
      expect(first.waiting, 1);
      expect(await jane.payees(), isEmpty);
      expect(await janes.store.read(s.spaceShareId), tip);

      // After a restart it is still kept, and the server is not asked for
      // it again.
      janes = await _join(jane, server, store: inDatabase());
      server.calls.clear();
      expect((await janes.once()).waiting, 1);
      expect(server.calls, ['GET batches?since=$tip']);

      // The owner's phone syncs: its file brings Jane the key, and
      // Brian's opens in the same sync.
      me.now += 3000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      final third = await janes.once();
      expect(third.failure, isNull);
      expect(third.received, 2);
      expect(third.waiting, 0);
      expect((await jane.repo.state())!.epoch, 1);
      expect(await jane.payees(), ['Naivas', 'Rent']);
      expect(await inDatabase().waiting(s.spaceShareId), isEmpty);
    });

    test('because its sender is new here is kept, and opens after the '
        "owner's file in the same pull", () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await share(me, {jane: ShareRole.member});
      // The owner adds Brian. Jane's phone has not heard of him.
      me.now += 1000;
      await share(me, {brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);

      // Brian's update reaches the server before the owner's.
      brian.now += 2000;
      await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
      expect((await brians.once()).sent, 2);
      me.now += 3000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();

      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 2);
      expect(r.waiting, 0);
      expect(await jane.payees(), ['Naivas', 'Rent']);
    });

    test('is kept for 30 days, and only so much from one sender', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      final s = (await jane.repo.state())!;

      // Brian's phone pushes 20 files that name a sender nobody knows,
      // and the owner's key pushes one that is too big to keep.
      for (var i = 0; i < 20; i++) {
        server.put(
          brians.key,
          padForSync(await _fromSomeoneNew(jane, 'made-up-file-$i')),
          to: janes.key,
          id: 'made-up-batch-$i',
        );
      }
      server.put(
        mine.key,
        padForSync(
          await _fromSomeoneNew(jane, 'made-up-big-file', bytes: 300 * 1024),
        ),
        to: janes.key,
      );
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();

      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.waiting, GroupSync.waitingFilesPerSender);
      expect(await jane.payees(), ['Rent']);
      final kept = await janes.store.waiting(s.spaceShareId);
      expect(kept.map((w) => w.from).toSet(), {brians.key});

      // Still waiting a day before the 30 are up, gone a day after.
      jane.now += const Duration(days: 29).inMilliseconds;
      expect((await janes.once()).waiting, GroupSync.waitingFilesPerSender);
      jane.now += const Duration(days: 2).inMilliseconds;
      expect((await janes.once()).waiting, 0);
      expect(await janes.store.waiting(s.spaceShareId), isEmpty);
    });

    test('was applied before: a pull that starts again passes over it, '
        'whatever has happened since', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      final s = (await jane.repo.state())!;

      brian.now += 1000;
      await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
      await brians.once();
      expect((await janes.once()).received, 1);
      // The owner removes Brian: a new key, and nothing more from him.
      await mine.once();
      me.now += 2000;
      await me.repo.remove(await brian.id);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      expect(server.members, isNot(contains(brians.key)));
      expect((await janes.once()).received, greaterThan(0));
      expect((await jane.repo.state())!.epoch, 1);
      final before = await jane.payees();

      // Her phone asks from the beginning again, as after the space's
      // cursor was forgotten. Brian's file is there, from someone since
      // removed and under the old key, and so are the owner's.
      await janes.store.write(s.spaceShareId, 0);
      final tip = server.lastCursor;
      final again = await janes.once();
      expect(again.failure, isNull);
      expect(again.received, 0);
      expect(again.waiting, 0);
      expect(await jane.payees(), before);
      expect(await janes.store.read(s.spaceShareId), tip);
    });
  });

  group('a read-only space', () {
    test('that cannot take a new member does not stop the owner', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      await janes.once();

      // Premium ends, and the owner adds Brian.
      server.readOnly = true;
      me.now += 1000;
      await share(me, {brian: ShareRole.member});
      final brianKey = GroupSyncClient.keyOf(
        (await me.repo.members())[await brian.id]!.signKey!,
      );

      final r = await mine.once();
      expect(r.failure, isNull);
      expect(r.readOnly, isTrue);
      expect(r.received, 1);
      expect(r.sent, 0);
      expect(await me.payees(), ['Naivas']);
      expect(server.calls, contains('PUT members/$brianKey'));
      expect(server.members, isNot(contains(brianKey)));
      // No licence on this phone: nothing to renew with.
      expect(server.calls, isNot(contains('PUT licence')));
    });

    test("is renewed by the owner's phone, once, and what waited "
        'goes', () async {
      const licence = 'pclic.1.made-up-payload.made-up-signature';
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer()..licences.add(licence);
      final mine = await _join(me, server);
      final janes = await _join(jane, server);

      server.readOnly = true;
      me.now += 1000;
      await share(me, {brian: ShareRole.member});
      final brians = await _join(brian, server);
      server.members.remove(brians.key);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);

      final r = await mine.once(licence: licence);
      expect(r.failure, isNull);
      expect(r.readOnly, isFalse);
      expect(server.readOnly, isFalse);
      // Brian is let in now, and both get the owner's update.
      expect(server.members, contains(brians.key));
      expect(r.sent, 2);
      expect(server.calls.where((c) => c == 'PUT licence'), hasLength(1));
      expect((await janes.once()).received, 1);
      expect(await jane.payees(), ['Rent']);

      // Not read-only any more: nothing is renewed on the next sync.
      await mine.once(licence: licence);
      expect(server.calls.where((c) => c == 'PUT licence'), hasLength(1));
    });

    test('is renewed when only a refused push says it is read-only', () async {
      const licence = 'pclic.1.made-up-payload.made-up-signature';
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer()
        ..licences.add(licence)
        ..readOnly = true;
      final mine = await _join(me, server);
      // A pull that does not say the space is read-only.
      server.instead = (r) => r.method == 'GET'
          ? syncAnswer({'batches': <Object>[], 'next': server.lastCursor})
          : null;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);

      final r = await mine.once(licence: licence);
      expect(r.failure, isNull);
      expect(r.readOnly, isFalse);
      expect(r.sent, 1);
      expect(server.calls.where((c) => c == 'PUT licence'), hasLength(1));
    });

    test("stays read-only when the phone's licence has run out too, and "
        'still receives', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      await janes.once();
      server.readOnly = true;
      me.now += 1000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);

      for (var sync = 1; sync <= 2; sync++) {
        final r = await mine.once(licence: 'pclic.1.run-out.made-up');
        expect(r.failure, isNull);
        expect(r.readOnly, isTrue);
        expect(r.sent, 0);
        // One try a sync, no more.
        expect(server.calls.where((c) => c == 'PUT licence'), hasLength(sync));
      }
      expect(await me.payees(), ['Naivas', 'Rent']);
    });

    test('is never renewed by a member', () async {
      const licence = 'pclic.1.made-up-payload.made-up-signature';
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer()
        ..licences.add(licence)
        ..readOnly = true;
      final janes = await _join(jane, server);
      final r = await janes.once(licence: licence);
      expect(r.readOnly, isTrue);
      expect(server.calls, isNot(contains('PUT licence')));
    });
  });

  test('cursors are the server\'s: large, and somewhere else once the '
      'space is made again', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await share(me, {jane: ShareRole.member});
    final s = (await jane.repo.state())!;
    final cash = await me.account('Cash box');
    final mineStore = MemorySyncCursorStore();
    final janeStore = SettingsSyncCursorStore(
      DriftAppSettingsRepository(jane.db),
    );
    // The top of the range the server starts a space in, the bottom of
    // it, and the largest number a phone holds exactly.
    const starts = [281479271677951, 4294967296, 9007199254740000];
    final payees = <String>[];
    for (final (i, first) in starts.indexed) {
      // The owner turned sync off and on: the space is made again, and
      // both phones still hold the cursor of the one before.
      final server = FakeSyncServer(firstCursor: first);
      final mine = await _join(me, server, store: mineStore);
      final janes = await _join(jane, server, store: janeStore);
      for (final payee in ['Rent $i', 'Water $i']) {
        me.now += 1000;
        await me.spend(cash, payee, 1000);
        payees.add(payee);
        expect((await mine.once()).sent, 1);
        final tip = server.lastCursor;
        final r = await janes.once();
        expect(r.failure, isNull);
        expect(r.received, 1);
        expect(await janeStore.read(s.spaceShareId), tip);
      }
      expect(server.lastCursor, greaterThan(first));
      expect(await jane.payees(), [...payees]..sort());
      // What she sends back reaches the owner from there too.
      jane.now += 1000;
      final janeCash = (await jane.db.select(jane.db.accounts).getSingle()).id;
      await jane.spend(janeCash, 'Naivas $i', 2340);
      payees.add('Naivas $i');
      expect((await janes.once()).sent, 1);
      final tip = server.lastCursor;
      expect((await mine.once()).failure, isNull);
      expect(await mineStore.read(s.spaceShareId), tip);
      expect(await me.payees(), [...payees]..sort());
    }
  });
}
