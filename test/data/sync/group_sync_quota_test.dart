// What phones do with the sync server's quotas (decision 0038): updates it
// dropped for a phone that was away, a space it holds as full, and sending
// a member everything again. Made-up names and amounts.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pesaclarity/src/data/sync/group_sync.dart';
import 'package:pesaclarity/src/data/sync/group_sync_client.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';

import '../../helpers/fake_sync_server.dart';
import '../../helpers/share_phones.dart';

/// [p]'s sync through [server], which takes it as a member.
Future<(GroupSync, String)> _join(Phone p, FakeSyncServer server) async {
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

Future<SyncResult> _once(GroupSync sync) =>
    sync.syncOnce(spaceName: 'Home at Kilimani');

Future<String> _idOf(Phone p, String name) async =>
    (await p.repo.members()).values.firstWhere((m) => m.name == name).id;

void main() {
  test('a pull says when the server dropped updates for this phone', () async {
    Future<SyncPull> pullWith(Map<String, Object?> answer) {
      final client = GroupSyncClient(
        server: Uri.parse('https://sync.example.test'),
        space: 'made-up-space-0001',
        seed: List.filled(32, 7),
        httpClient: MockClient((_) async => syncAnswer(answer)),
      );
      return client.pull(0);
    }

    const base = {'batches': <Object>[], 'next': 5, 'more': false};
    expect((await pullWith({...base, 'missed': true})).missed, isTrue);
    expect((await pullWith({...base, 'missed': false})).missed, isFalse);
    // A server from before quotas says nothing of it.
    expect((await pullWith(base)).missed, isFalse);
  });

  test('a sync carries it, and still takes what came', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await share(me, {jane: ShareRole.member});
    final server = FakeSyncServer();
    final (mine, _) = await _join(me, server);
    final (janes, _) = await _join(jane, server);
    await me.spend(await me.account('Cash box'), 'Rent', 25000);
    await _once(mine);

    // The same server, with each pull of Jane's phone saying it dropped
    // something for her.
    final s = (await jane.repo.state())!;
    final told = GroupSync(
      jane.repo,
      GroupSyncClient(
        server: Uri.parse('https://sync.example.test'),
        space: s.spaceShareId,
        seed: s.seed,
        httpClient: MockClient((r) async {
          // The mock has sent the request; the server needs its own copy.
          final copy = http.Request(r.method, r.url)
            ..headers.addAll(r.headers)
            ..bodyBytes = r.bodyBytes;
          final answer = await http.Response.fromStream(
            await server.client.send(copy),
          );
          if (r.method != 'GET') return answer;
          final body = jsonDecode(answer.body) as Map<String, Object?>;
          return syncAnswer({...body, 'missed': true});
        }),
        nowMillis: () => jane.now,
      ),
      MemorySyncCursorStore(),
      nowMillis: () => jane.now,
    );
    final r = await _once(told);
    expect((r.missed, r.received, r.failure), (true, 1, null));
    expect(await jane.payees(), ['Rent']);
    expect((await _once(janes)).missed, isFalse);
  });

  test(
    'a full space stops sending for that sync; what waits goes later',
    () async {
      final me = Phone('Achieng');
      final jane = Phone('Jane Wairimu');
      final brian = Phone('Brian');
      final wanjiru = Phone('Wanjiru');
      await share(me, {
        jane: ShareRole.member,
        brian: ShareRole.member,
        wanjiru: ShareRole.member,
      });
      final server = FakeSyncServer();
      final (mine, _) = await _join(me, server);
      final (janes, _) = await _join(jane, server);
      await _join(brian, server);
      await _join(wanjiru, server);
      await me.spend(await me.account('Cash box'), 'Rent', 25000);

      server.instead = (r) =>
          r.method == 'POST' ? syncError(409, 'storage_full') : null;
      final full = await _once(mine);
      expect(
        full.failure,
        isA<GroupSyncException>().having((e) => e.storageFull, 'full', isTrue),
      );
      expect(full.sent, 0);
      // One refusal is enough: the others are not tried.
      expect(server.calls.where((c) => c == 'POST batches'), hasLength(1));
      // Pulling still works.
      expect(server.calls, contains(startsWith('GET batches')));

      server.instead = null;
      final later = await _once(mine);
      expect((later.sent, later.failure), (3, null));
      await _once(janes);
      expect(await jane.payees(), ['Rent']);
    },
  );

  test('sending a member everything again: the whole space, once, and '
      'nothing changes on their phone', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    await share(me, {jane: ShareRole.member});
    final server = FakeSyncServer();
    final (mine, _) = await _join(me, server);
    final (janes, _) = await _join(jane, server);
    final cash = await me.account('Cash box');
    await me.spend(cash, 'Rent', 25000);
    me.now += 1000;
    await me.spend(cash, 'Water', 800);
    expect((await _once(mine)).sent, 1);
    expect((await _once(janes)).received, 1);
    // Each phone passes on what it got; then neither has anything new.
    for (var quiet = false; !quiet;) {
      quiet = (await _once(mine)).sent + (await _once(janes)).sent == 0;
    }

    await me.repo.sendEverythingAgain(await _idOf(me, 'Jane Wairimu'));
    final again = await me.repo.buildUpdate(
      await _idOf(me, 'Jane Wairimu'),
      spaceName: 'Home at Kilimani',
    );
    expect(again.added, greaterThanOrEqualTo(2));
    expect((await _once(mine)).sent, 1);
    expect((await _once(mine)).sent, 0);
    final r = await _once(janes);
    expect((r.received, r.failure), (1, null));
    expect(await jane.payees(), ['Rent', 'Water']);
  });

  test('sending everything again is for that member alone', () async {
    final me = Phone('Achieng');
    final jane = Phone('Jane Wairimu');
    final brian = Phone('Brian');
    await share(me, {jane: ShareRole.member, brian: ShareRole.member});
    Future<int> sentTo(String name) async {
      final id = await _idOf(me, name);
      return (await me.repo.peers())
          .firstWhere((p) => p.memberId == id)
          .sentUpTo;
    }

    final brians = await sentTo('Brian');
    expect(brians, greaterThan(0));
    await me.repo.sendEverythingAgain(await _idOf(me, 'Jane Wairimu'));
    expect(await sentTo('Jane Wairimu'), 0);
    expect(await sentTo('Brian'), brians);
  });
}
