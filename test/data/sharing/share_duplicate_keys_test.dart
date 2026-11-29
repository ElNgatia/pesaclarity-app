import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/sync/group_sync.dart';
import 'package:pesaclarity/src/data/sync/group_sync_client.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../helpers/fake_sync_server.dart';
import '../../helpers/share_phones.dart';

/// A join request for "Mallory" with [key] and [sign], as anyone who has
/// seen the member list could make one.
String _request({List<int>? key, List<int>? sign}) => ShareCodec().joinRequest(
  name: 'Mallory',
  publicKey: key ?? randomBytes(32),
  signKey: sign ?? randomBytes(32),
);

/// [p]'s sync with [server], which already has it as a member.
Future<(GroupSync, String)> _synced(Phone p, FakeSyncServer server) async {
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
  return (
    GroupSync(p.repo, client, MemorySyncCursorStore(), nowMillis: () => p.now),
    key,
  );
}

void main() {
  test('a join request with a key someone in the space has, or had, is '
      'refused, and nobody is added', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final brian = Phone('Brian');
    await share(me, {jane: ShareRole.member, brian: ShareRole.member});
    me.now += 1000;
    await me.repo.remove(await brian.id);
    final members = await me.repo.members();
    final owner = members[await me.id]!;
    final janes = members[await jane.id]!;
    final brians = members[await brian.id]!;
    expect(brians.removed, isTrue);

    for (final (what, request) in [
      ("Jane's X25519 key", _request(key: janes.publicKey)),
      ("Jane's signing key", _request(sign: janes.signKey)),
      ("the owner's X25519 key", _request(key: owner.publicKey)),
      ("the owner's signing key", _request(sign: owner.signKey)),
      ("removed Brian's X25519 key", _request(key: brians.publicKey)),
      ("removed Brian's signing key", _request(sign: brians.signKey)),
    ]) {
      await expectLater(
        me.repo.invite(
          request: request,
          role: ShareRole.member,
          spaceName: 'Home at Kilimani',
        ),
        throwsA(isA<ShareFileException>()),
        reason: what,
      );
      expect((await me.repo.members()).keys, members.keys, reason: what);
    }
    // Keys of its own still get in.
    final (_, member, _) = await me.repo.invite(
      request: _request(),
      role: ShareRole.member,
      spaceName: 'Home at Kilimani',
    );
    expect((await me.repo.members())[member.id]!.name, 'Mallory');
  });

  test("removing a record that names a member's signing key never takes "
      'that member off the server', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final brian = Phone('Brian');
    await share(me, {jane: ShareRole.member, brian: ShareRole.member});
    // Mallory joined with keys of her own; an older version let a join
    // request name Jane's signing key, so her record is made to say so,
    // as that version would have written it.
    final (_, mallory, _) = await me.repo.invite(
      request: _request(),
      role: ShareRole.member,
      spaceName: 'Home at Kilimani',
    );
    final janeSign = (await me.repo.members())[await jane.id]!.signKey!;
    final row =
        await (me.db.select(me.db.shareChanges)..where(
              (c) => c.record.equals(mallory.id) & c.field.equals(insertField),
            ))
            .getSingle();
    final value = jsonDecode(row.value!) as Map<String, Object?>;
    await (me.db.update(
      me.db.shareChanges,
    )..where((c) => c.seq.equals(row.seq))).write(
      ShareChangesCompanion(
        value: Value(jsonEncode({...value, 'sign': janeSign})),
      ),
    );
    expect((await me.repo.members())[mallory.id]!.signKey, janeSign);

    final server = FakeSyncServer();
    final (sync, _) = await _synced(me, server);
    final janeKey = GroupSyncClient.keyOf(janeSign);
    final brianKey = GroupSyncClient.keyOf(
      (await me.repo.members())[await brian.id]!.signKey!,
    );
    await sync.syncOnce(spaceName: 'Home at Kilimani');
    expect(server.members, containsAll([janeKey, brianKey]));

    // The owner removes Mallory, then Brian.
    me.now += 1000;
    await me.repo.remove(mallory.id);
    me.now += 1000;
    await me.repo.remove(await brian.id);
    server.calls.clear();
    for (var i = 0; i < 2; i++) {
      expect(
        (await sync.syncOnce(spaceName: 'Home at Kilimani')).failure,
        isNull,
      );
    }
    expect(server.calls, isNot(contains('DELETE members/$janeKey')));
    expect(server.members, contains(janeKey));
    // A key nobody still holds goes, as before.
    expect(server.calls, contains('DELETE members/$brianKey'));
    expect(server.members, isNot(contains(brianKey)));
  });
}
