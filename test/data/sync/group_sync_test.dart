import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/core/share/sync_batch.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/repositories/share_repository.dart';
import 'package:pesaclarity/src/data/sync/group_sync.dart';
import 'package:pesaclarity/src/data/sync/group_sync_client.dart';
import 'package:pesaclarity/src/data/sync/group_sync_store.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';

import '../../helpers/fake_sync_server.dart';
import '../../helpers/share_phones.dart';
import '../../helpers/sync_batch_spec.dart';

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
  SyncBatchOpener open = openSyncBatch,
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
    GroupSync(p.repo, client, cursors, nowMillis: () => p.now, openBatch: open),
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

/// [file] sealed whole, as [from]'s phone sends it to [to].
Future<Uint8List> _sealed(Phone from, Phone to, List<int> file) async {
  final s = (await from.repo.state())!;
  return sealSyncBatch(
    file,
    space: s.spaceShareId,
    me: await ShareKeyPair.fromSeed(s.seed),
    theirPublic: (await from.repo.members())[await to.id]!.publicKey!,
  );
}

/// What [from]'s phone would send [to] next, sealed whole.
Future<Uint8List> _nextBatch(Phone from, Phone to) async => _sealed(
  from,
  to,
  (await from.repo.buildUpdate(
    await to.id,
    spaceName: 'Home at Kilimani',
  )).bytes,
);

/// A batch for [to] from a key pair nobody has heard of: one that may open
/// later, with [bytes] of filling.
Future<Uint8List> _fromSomeoneNew(Phone to, {int bytes = 0}) async {
  final s = (await to.repo.state())!;
  return sealSyncBatch(
    randomBytes(bytes),
    space: s.spaceShareId,
    me: await ShareKeyPair.generate(),
    theirPublic: (await to.repo.members())[s.myMemberId]!.publicKey!,
  );
}

/// A signing key no phone has, as a server could make up: the [n]th.
String _madeUpKey(int n) => 'made-up-sender-$n'.padRight(43, '0');

/// [size] bytes shaped like a batch that open for no key.
Uint8List _shaped(int size) => Uint8List(size)..[0] = syncBatchFormat;

/// What [p]'s phone has kept waiting.
Future<List<WaitingFile>> _kept(Phone p, _Synced x) async =>
    x.store.waiting((await p.repo.state())!.spaceShareId);

/// [batch] as the server stores it.
List<int> _stored(Map<String, Object?> batch) =>
    base64Url.decode(base64Url.normalize(batch['data']! as String));

bool _same(List<int> a, List<int> b) =>
    a.length == b.length &&
    [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((x) => x);

/// Whether [needle] appears anywhere in [haystack].
bool _contains(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// [file] the way the app padded it before decision 0037: its length in
/// clear, the file, zeros.
Uint8List _formatOne(List<int> file) {
  final out = Uint8List(syncSizeSteps.firstWhere((s) => s >= file.length + 4));
  ByteData.sublistView(out).setUint32(0, file.length);
  return out..setRange(4, 4 + file.length, file);
}

void main() {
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

      // Only ciphertext reached the server, one size step long.
      final stored = _stored(server.batches.single);
      expect(stored, hasLength(1024));
      expect(isSyncBatch(stored), isTrue);
      expect(_contains(stored, utf8.encode('KPLC')), isFalse);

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
    server.put(
      brians.key,
      await _sealed(brian, jane, old.bytes),
      to: janes.key,
    );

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
        await _join(jane, server);
        // A payee name that does not compress, past what a batch holds.
        await me.spend(
          await me.account('Cash box'),
          base64.encode(randomBytes(largestSyncFile)),
          1,
        );
        final r = await mine.once();
        expect(r.failure, _refused(413, 'too_large'));
        expect(r.sent, 0);
        expect(server.calls, isNot(contains('POST batches')));
        // A body that is not one size step is not sent either.
        await expectLater(
          mine.client.push(
            mine.client.newBatchId(),
            List.filled(1500, 0),
            toSignKey: (await me.repo.members())[await jane.id]!.signKey!,
          ),
          throwsA(_refused(400, 'not_padded')),
        );
        expect(server.calls, isNot(contains('POST batches')));
      },
    );
  });

  group('a batch sealed whole (decision 0037)', () {
    test('goes between every role, and opens only for its recipient', () async {
      final owner = Phone('Wanjiku', kind: SpaceKind.savingsGroup);
      final treasurer = Phone('Otieno', kind: SpaceKind.savingsGroup);
      final member = Phone('Jane Wairimu', kind: SpaceKind.savingsGroup);
      final viewer = Phone('Brian', kind: SpaceKind.savingsGroup);
      final phones = [owner, treasurer, member, viewer];
      // The group's cash box, in the space before anyone joins.
      await owner.account('Cash box');
      await _shareAll(owner, {
        treasurer: ShareRole.treasurer,
        member: ShareRole.member,
        viewer: ShareRole.viewer,
      });
      final server = FakeSyncServer();
      final synced = [for (final p in phones) await _join(p, server)];

      for (final (i, p) in [owner, treasurer, member].indexed) {
        p.now += 1000 * (i + 1);
        final cash = (await p.db.select(p.db.accounts).getSingle()).id;
        await p.spend(cash, 'Payee $i', 100);
      }
      for (var round = 0; round < 2; round++) {
        for (final x in synced) {
          expect((await x.once()).failure, isNull);
        }
      }
      for (final p in phones) {
        expect(await p.payees(), ['Payee 0', 'Payee 1', 'Payee 2']);
      }
      expect(server.batches.where((b) => b['from'] == synced[3].key), isEmpty);

      // Every batch is for one member, and only that member's phone opens
      // it, with its sender's key and no other.
      final pairs = <String, ShareKeyPair>{};
      final keys = <String, List<int>>{};
      for (final (i, p) in phones.indexed) {
        final s = (await p.repo.state())!;
        pairs[synced[i].key] = await ShareKeyPair.fromSeed(s.seed);
        keys[synced[i].key] = pairs[synced[i].key]!.publicKey;
      }
      final space = (await owner.repo.state())!.spaceShareId;
      final recipients = <String>{};
      for (final b in server.batches) {
        final batch = _stored(b);
        final from = b['from']! as String;
        final to = b['to']! as String;
        recipients.add(to);
        expect(isSyncBatch(batch), isTrue);
        for (final reader in pairs.keys) {
          for (final sender in keys.keys) {
            final opened = await openSyncBatch(
              batch,
              space: space,
              me: pairs[reader]!,
              theirPublic: keys[sender]!,
            );
            final theirs = reader == to && sender == from;
            expect(opened != null, theirs, reason: '$reader opens $sender');
          }
        }
      }
      expect(recipients, {for (final x in synced) x.key});
    });

    test("brings the owner's first file to a new member, whose phone has not "
        "had the owner's signing key", () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await me.repo.start(myName: me.name);
      final (request, pair, _) = await ShareRepository.makeJoinRequest(
        jane.name,
      );
      final (invite, _, _) = await me.repo.invite(
        request: request,
        role: ShareRole.member,
        spaceName: 'Home at Kilimani',
      );
      await jane.repo.join(invite, mine: pair, myName: jane.name);
      final ownerId = await me.id;
      expect((await jane.repo.members())[ownerId]!.signKey, isNull);
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);

      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      expect((await mine.once()).sent, 1);
      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.waiting, 0);
      expect(await jane.payees(), ['Rent']);
      expect((await jane.repo.members())[ownerId]!.signKey, isNotNull);
      // With the owner's signing key, her phone sends to the owner in the
      // same sync, and from then on.
      expect(r.sent, 1);
      jane.now += 1000;
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      expect((await janes.once()).sent, 1);
      expect((await mine.once()).received, 2);
      expect(await me.payees(), ['Naivas', 'Rent']);
    });

    test('sent after a removal opens for no key the removed member has, '
        'even handed to them', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      await brians.once();

      me.now += 1000;
      await me.repo.remove(await brian.id);
      await me.spend(await me.account('Cash box'), 'Water', 800);
      final before = server.batches.length;
      await mine.once();
      await janes.once();
      jane.now += 2000;
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      expect((await janes.once()).sent, 1);
      final after = server.batches.sublist(before);
      expect(after, isNotEmpty);
      expect(after.map((b) => b['to']), isNot(contains(brians.key)));
      expect(server.members, isNot(contains(brians.key)));

      // Every key Brian's phone holds, tried on every batch since.
      final s = (await brian.repo.state())!;
      final his = await ShareKeyPair.fromSeed(s.seed);
      final known = [
        for (final m in (await brian.repo.members()).values) m.publicKey!,
      ];
      for (final b in after) {
        for (final key in known) {
          expect(
            await openSyncBatch(
              _stored(b),
              space: s.spaceShareId,
              me: his,
              theirPublic: key,
            ),
            isNull,
          );
        }
      }
      // Handed to him all the same, by a server let him back in.
      server.members.add(brians.key);
      for (final b in after) {
        server.put(b['from']! as String, _stored(b), to: brians.key);
      }
      final r = await brians.once();
      expect(r.received, 0);
      expect(r.waiting, 0);
      expect(await brian.payees(), ['Rent']);
    });

    test('is stored with no space id, member id, epoch or length in it, '
        'after a key change too', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      final otieno = Phone('Otieno');
      await _shareAll(me, {
        jane: ShareRole.member,
        brian: ShareRole.viewer,
        otieno: ShareRole.member,
      });
      final server = FakeSyncServer();
      final phones = [me, jane, brian, otieno];
      final synced = [for (final p in phones) await _join(p, server)];
      await me.spend(await me.account('Cash box'), 'KPLC tokens', 1000);
      for (final x in synced.take(3)) {
        await x.once();
      }
      // A key change: every file from here carries the new key.
      me.now += 1000;
      await me.repo.remove(await otieno.id);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      jane.now += 2000;
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      for (var round = 0; round < 2; round++) {
        for (final x in synced.take(3)) {
          await x.once();
        }
      }
      expect((await jane.repo.state())!.epoch, 1);
      expect(await brian.payees(), ['KPLC tokens', 'Naivas', 'Rent']);

      final s = (await me.repo.state())!;
      final ids = [for (final p in phones) await p.id];
      final byKey = {for (final (i, x) in synced.indexed) x.key: phones[i]};
      final codec = ShareCodec();
      var withNewKey = 0;
      for (final b in server.batches) {
        final batch = _stored(b);
        // What is inside, opened by its recipient: a file with its header
        // in clear, as files shared by hand have.
        final file = (await openSyncBatch(
          batch,
          space: s.spaceShareId,
          me: await ShareKeyPair.fromSeed(
            (await byKey[b['to']]!.repo.state())!.seed,
          ),
          theirPublic: (await ShareKeyPair.fromSeed(
            (await byKey[b['from']]!.repo.state())!.seed,
          )).publicKey,
        ))!;
        final header = codec.readHeader(file);
        expect(_contains(file, utf8.encode(s.spaceShareId)), isTrue);
        if (header.rekeyWrapped != null) withNewKey++;
        final length = Uint8List(4);
        ByteData.sublistView(length).setUint32(0, file.length);
        for (final needle in [
          utf8.encode(s.spaceShareId),
          for (final id in ids) utf8.encode(id),
          utf8.encode(header.file),
          utf8.encode('"epoch":${header.epoch}'),
          utf8.encode('epoch'),
          ascii.encode('PCSHARE'),
          length,
          utf8.encode(header.at.toUtc().toIso8601String()),
          utf8.encode('KPLC'),
          utf8.encode('Naivas'),
        ]) {
          expect(_contains(batch, needle), isFalse, reason: '$needle');
        }
        // Nor is the batch id the file's.
        expect(b['id'], hasLength(22));
        expect(b['id'], isNot(header.file));
      }
      expect(withNewKey, greaterThan(0));
    });
  });

  group('what waits', () {
    test('is no more than 64 batches or 2 MiB a space, whoever the server '
        'says sent them', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      await _join(me, server);
      final janes = await _join(jane, server);
      // A server that makes up 12 senders, with as many batches each as
      // one sender may keep waiting.
      for (var n = 0; n < 12; n++) {
        for (var i = 0; i < GroupSync.waitingFilesPerSender; i++) {
          server.put(_madeUpKey(n), _shaped(1024), to: janes.key);
        }
      }
      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.waiting, GroupSync.waitingFilesPerSpace);
      final kept = await _kept(jane, janes);
      expect(kept, hasLength(64));
      expect({for (final w in kept) w.from}, hasLength(4));

      // By size: five made-up senders with 512 KiB each.
      final otherMe = Phone('Achieng');
      final otherJane = Phone('Jane Wairimu');
      await share(otherMe, {otherJane: ShareRole.member});
      final other = FakeSyncServer();
      await _join(otherMe, other);
      final otherJanes = await _join(otherJane, other);
      for (var n = 0; n < 5; n++) {
        other.put(_madeUpKey(n), _shaped(512 * 1024), to: otherJanes.key);
      }
      final big = await otherJanes.once();
      expect(big.failure, isNull);
      expect(big.waiting, 4);
      final bytes = [for (final w in await _kept(otherJane, otherJanes)) w.file]
          .fold<int>(0, (n, f) => n + f.length);
      expect(bytes, GroupSync.waitingBytesPerSpace);
    });

    test('is up to 512 KiB from one sender, as padded: three updates of '
        'about 70 KiB under a key not here yet all come in', () async {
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
      final janes = await _join(jane, server);

      // Brian's phone has the new key before Jane's does.
      me.now += 1000;
      await me.repo.remove(await otieno.id);
      await me.sendTo(brian);
      final cash = await brian.account('Brian cash');
      for (var i = 0; i < 3; i++) {
        brian.now += 1000;
        // A name that does not compress: about 70 KiB of update.
        await brian.spend(
          cash,
          'P$i-${base64.encode(randomBytes(70 * 1024))}',
          1,
        );
        expect((await brians.once()).failure, isNull);
      }
      final toJane = [
        for (final b in server.batches)
          if (b['to'] == janes.key) _stored(b).length,
      ];
      expect(toJane, [128 * 1024, 128 * 1024, 128 * 1024]);
      final first = await janes.once();
      expect(first.received, 0);
      expect(first.waiting, 3);

      me.now += 1000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      final second = await janes.once();
      expect(second.failure, isNull);
      expect(second.received, 4);
      expect(second.waiting, 0);
      expect(
        [for (final p in await jane.payees()) p.split('-').first],
        ['P0', 'P1', 'P2', 'Rent'],
      );

      // From one made-up sender, five of 128 KiB: four fit.
      for (var i = 0; i < 5; i++) {
        server.put(_madeUpKey(0), _shaped(128 * 1024), to: janes.key);
      }
      expect((await janes.once()).waiting, 4);
    });
  });

  group('the keys tried', () {
    test('are one a batch: the member the server names, none for a key no '
        "member has, and the owner's only while the phone lacks the owner's "
        'signing key', () async {
      final tried = <List<int>>[];
      Future<Uint8List?> counting(
        List<int> body, {
        required String space,
        required ShareKeyPair me,
        required List<int> theirPublic,
      }) {
        tried.add(theirPublic);
        return openSyncBatch(
          body,
          space: space,
          me: me,
          theirPublic: theirPublic,
        );
      }

      Future<List<String>> names(Phone p, List<List<int>> keys) async {
        final members = (await p.repo.members()).values;
        return [
          for (final k in keys)
            members.firstWhere((m) => _same(m.publicKey!, k)).name,
        ];
      }

      // Jane's phone has every member's keys.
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
      await _join(me, server);
      final brians = await _join(brian, server);
      final otienos = await _join(otieno, server);
      final janes = await _join(jane, server, open: counting);
      Future<SyncResult> after(String from, List<int> batch) async {
        tried.clear();
        server.put(from, batch, to: janes.key);
        return janes.once();
      }

      await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
      expect(
        (await after(brians.key, await _nextBatch(brian, jane))).received,
        1,
      );
      expect(await names(jane, tried), ['Brian']);
      expect((await after(otienos.key, _shaped(1024))).waiting, 0);
      expect(await names(jane, tried), ['Otieno']);
      // A key no member has: none, as it comes or when it is tried again.
      expect((await after(_madeUpKey(1), _shaped(1024))).waiting, 1);
      expect(tried, isEmpty);

      // A phone that joined by invite alone and has had nothing since.
      final owner = Phone('Wanjiku');
      final wanjiru = Phone('Wanjiru');
      await owner.repo.start(myName: owner.name);
      final (request, pair, _) = await ShareRepository.makeJoinRequest(
        wanjiru.name,
      );
      final (invite, _, _) = await owner.repo.invite(
        request: request,
        role: ShareRole.member,
        spaceName: 'Home at Kilimani',
      );
      await wanjiru.repo.join(invite, mine: pair, myName: wanjiru.name);
      final second = FakeSyncServer();
      final owners = await _join(owner, second);
      final wanjirus = await _join(wanjiru, second, open: counting);
      tried.clear();
      second.put(_madeUpKey(2), _shaped(1024), to: wanjirus.key);
      expect((await wanjirus.once()).waiting, 1);
      // The owner's key, once as it came and once when what waits was
      // tried again; no other.
      expect(await names(wanjiru, tried), ['Wanjiku', 'Wanjiku']);
      await owner.spend(await owner.account('Cash box'), 'Rent', 25000);
      await owners.once();
      tried.clear();
      final r = await wanjirus.once();
      expect(r.received, 1);
      // The owner's batch with the owner's key; after it, the phone has the
      // owner's signing key, and the made-up one is tried with none.
      expect(await names(wanjiru, tried), ['Wanjiku']);
      expect(r.waiting, 1);
    });
  });

  group('the format before decision 0037', () {
    test('is passed over from the server', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      await share(me, {jane: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      final out = await me.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      );
      server.put(mine.key, _formatOne(out.bytes), to: janes.key);
      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 0);
      expect(r.waiting, 0);
      expect(await jane.payees(), isEmpty);
      // By hand, the same file opens: files shared by hand keep it.
      await jane.repo.apply(out.bytes);
      expect(await jane.payees(), ['Rent']);
    });

    test('is still read in what an older version kept waiting', () async {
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
      SyncCursorStore inDatabase() =>
          SettingsSyncCursorStore(DriftAppSettingsRepository(jane.db));
      final janes = await _join(jane, server, store: inDatabase());
      final s = (await jane.repo.state())!;

      // Brian's phone gets the new key first, and his next update to Jane
      // is under it. An older version of Jane's phone took it out of its
      // batch and kept it waiting, as it kept every waiting file.
      me.now += 1000;
      await me.repo.remove(await otieno.id);
      await me.sendTo(brian);
      brian.now += 2000;
      await brian.spend(await brian.account('Brian cash'), 'Naivas', 2340);
      final old = await brian.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      );
      await brian.repo.markSent(old);
      await inDatabase().keepWaiting(s.spaceShareId, [
        WaitingFile(
          id: 'old-batch-0000000001',
          from: brians.key,
          since: jane.now,
          file: old.bytes,
        ),
      ]);

      final first = await janes.once();
      expect(first.failure, isNull);
      expect(first.received, 0);
      expect(first.waiting, 1);
      expect(
        (await inDatabase().waiting(s.spaceShareId)).single.file,
        old.bytes,
      );

      // The owner's file brings the key, and the old one opens.
      me.now += 3000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      final second = await janes.once();
      expect(second.failure, isNull);
      expect(second.received, 2);
      expect(second.waiting, 0);
      expect(await jane.payees(), ['Naivas', 'Rent']);
      expect(await inDatabase().waiting(s.spaceShareId), isEmpty);
      expect(brians.key, isNotEmpty);
    });
  });

  group('a file this phone refuses', () {
    test('for good is passed over, each on its own, and what follows comes '
        'in', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      final s = (await jane.repo.state())!;

      // What Brian's phone, or the server, could put there.
      final forJane = await brian.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      );
      final forOwner = await brian.repo.buildUpdate(
        await me.id,
        spaceName: 'Home at Kilimani',
      );
      final ownersForJane = await me.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      );
      final sealed = await _sealed(brian, jane, forJane.bytes);
      final cases = <String, (String, List<int>)>{
        'bytes that are not a batch': (brians.key, List.filled(1024, 7)),
        'random bytes shaped like a batch': (
          brians.key,
          [syncBatchFormat, ...randomBytes(1023)],
        ),
        'his real file in format 1, header and length in clear': (
          brians.key,
          _formatOne(forJane.bytes),
        ),
        'his batch for her with one byte changed': (
          brians.key,
          Uint8List.fromList(sealed)..[700] ^= 1,
        ),
        'his batch for the owner': (
          brians.key,
          await _sealed(brian, me, forOwner.bytes),
        ),
        'his batch for her with no update file inside': (
          brians.key,
          await _sealed(brian, jane, List.filled(300, 7)),
        ),
        "his batch for her with the owner's file to her inside": (
          brians.key,
          await _sealed(brian, jane, ownersForJane.bytes),
        ),
        "his real batch for her, said to be the owner's": (mine.key, sealed),
        "her own batch for the owner, handed back to her as the owner's": (
          mine.key,
          await _nextBatch(jane, me),
        ),
      };
      for (final MapEntry(key: what, value: (from, batch)) in cases.entries) {
        server.put(from, batch, to: janes.key);
        final r = await janes.once();
        expect(r.failure, isNull, reason: what);
        expect(r.received, 0, reason: what);
        expect(r.waiting, 0, reason: what);
        expect(await janes.store.waiting(s.spaceShareId), isEmpty);
      }

      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      expect((await mine.once()).sent, 2);
      final tip = server.lastCursor;
      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.waiting, 0);
      expect(await jane.payees(), ['Rent']);
      // The cursor is past all of it: none is asked for again.
      expect(await janes.store.read(s.spaceShareId), tip);
      server.calls.clear();
      expect((await janes.once()).received, 0);
      expect(server.calls, ['GET batches?since=$tip']);
    });

    test("said to be the owner's while the phone lacks the owner's signing "
        "key, is not taken as the owner's, and is passed over once it has "
        'it', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await me.repo.start(myName: me.name);
      // Jane joins by invite alone: her phone has the owner's X25519 key
      // and not the owner's signing key.
      final (request, pair, _) = await ShareRepository.makeJoinRequest(
        jane.name,
      );
      final (invite, _, _) = await me.repo.invite(
        request: request,
        role: ShareRole.member,
        spaceName: 'Home at Kilimani',
      );
      await jane.repo.join(invite, mine: pair, myName: jane.name);
      await share(me, {brian: ShareRole.member});
      final ownerId = await me.id;
      expect((await jane.repo.members())[ownerId]!.signKey, isNull);
      final server = FakeSyncServer();
      final mine = await _join(me, server);
      final janes = await _join(jane, server);
      await _join(brian, server);

      await brian.spend(await brian.account('Brian cash'), 'Not the owner', 7);
      final briansFile = (await brian.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      )).bytes;
      final ownersFile = (await me.repo.buildUpdate(
        await jane.id,
        spaceName: 'Home at Kilimani',
      )).bytes;
      server
        // Brian's real batch for her, said to be the owner's.
        ..put(mine.key, await _sealed(brian, jane, briansFile), to: janes.key)
        // The owner's real file to her, in Brian's seal, as the owner's.
        ..put(mine.key, await _sealed(brian, jane, ownersFile), to: janes.key)
        // Bytes shaped like a batch, as the owner's.
        ..put(mine.key, _shaped(1024), to: janes.key);
      // The owner's key opens none of them: they may be from someone her
      // phone has not heard of yet, so they wait.
      final first = await janes.once();
      expect(first.failure, isNull);
      expect(first.received, 0);
      expect(first.waiting, 3);
      expect(await jane.payees(), isEmpty);

      // The owner's real update brings the owner's signing key; then the
      // three are the owner's by the server's word, do not open with the
      // owner's key, and go for good.
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();
      final second = await janes.once();
      expect(second.failure, isNull);
      expect(second.received, 1);
      expect(second.waiting, 0);
      expect(await jane.payees(), ['Rent']);
      expect((await jane.repo.members())[ownerId]!.signKey, isNotNull);
    });

    test('whose length runs past its end is passed over, not kept', () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      await _shareAll(me, {jane: ShareRole.member, brian: ShareRole.member});
      final server = FakeSyncServer();
      await _join(me, server);
      final janes = await _join(jane, server);
      final brians = await _join(brian, server);
      final s = (await brian.repo.state())!;
      final his = await ShareKeyPair.fromSeed(s.seed);
      final hers = (await brian.repo.members())[await jane.id]!.publicKey!;
      // Sealed with Brian's real key for her, the length past the end.
      for (final length in [1024 - syncBatchOverhead + 1, 0xffffffff]) {
        server.put(
          brians.key,
          await forgeSyncBatch(
            specPlain([7, 7, 7], 1024, length: length),
            secret: await rawX25519(s.seed, hers),
            space: s.spaceShareId,
            sender: his.publicKey,
            recipient: hers,
          ),
          to: janes.key,
        );
        final r = await janes.once();
        expect(r.failure, isNull, reason: '$length');
        expect(r.received, 0);
        expect(r.waiting, 0);
      }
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

      // Someone Jane's phone has not heard of pushes 20 batches it cannot
      // open yet, and someone else one that is too big to keep. Brian's
      // own key, which her phone knows, pushes one that does not open:
      // that one never will.
      const newKey = 'a-member-key-nobody-has-heard-of-0000000001';
      for (var i = 0; i < 20; i++) {
        server.put(
          newKey,
          await _fromSomeoneNew(jane),
          to: janes.key,
          id: 'made-up-batch-$i',
        );
      }
      server
        ..put(
          'a-member-key-nobody-has-heard-of-0000000002',
          await _fromSomeoneNew(jane, bytes: 600 * 1024),
          to: janes.key,
        )
        ..put(brians.key, await _fromSomeoneNew(jane), to: janes.key);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await mine.once();

      final r = await janes.once();
      expect(r.failure, isNull);
      expect(r.received, 1);
      expect(r.waiting, GroupSync.waitingFilesPerSender);
      expect(await jane.payees(), ['Rent']);
      final kept = await janes.store.waiting(s.spaceShareId);
      expect(kept.map((w) => w.from).toSet(), {newKey});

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
