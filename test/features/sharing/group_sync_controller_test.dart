import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pesaclarity/src/config/server_config.dart';
import 'package:pesaclarity/src/core/network/connection_errors.dart';
import 'package:pesaclarity/src/core/network/pinned_http_client.dart';
import 'package:pesaclarity/src/core/network/trusted_roots.dart';
import 'package:pesaclarity/src/core/share/share_codec.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/data/sync/group_sync.dart';
import 'package:pesaclarity/src/data/sync/group_sync_client.dart';
import 'package:pesaclarity/src/data/sync/group_sync_store.dart';
import 'package:pesaclarity/src/domain/sharing/share_model.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/sharing/application/group_sync_controller.dart';
import 'package:pesaclarity/src/features/sharing/application/share_providers.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';

import '../../core/network/test_certificate.dart';
import '../../helpers/fake_sync_server.dart';
import '../../helpers/share_phones.dart';

const _kilimani = Space(
  id: 'kilimani',
  name: 'Home at Kilimani',
  kind: SpaceKind.household,
);

/// A sync server that answers by script, and counts what it was asked.
class ScriptedServer {
  final calls = <String>[];
  bool spaceExists = false;
  bool readOnly = false;

  /// Whether pulls say the server dropped updates for this phone.
  bool missed = false;

  /// Errors to answer pulls with, in turn, before answering normally.
  final pullErrors = <Object>[];

  /// Refusals to answer pushes with, in turn, before taking them.
  final pushErrors = <(int, String)>[];

  /// The licences the space was made with.
  final licences = <Object?>[];

  /// When set, every call fails with it.
  (int, String)? refuse;

  late final client = MockClient((r) async {
    final what = '${r.method} ${r.url.path.split('/').skip(4).join('/')}';
    calls.add(what);
    if (refuse case (final status, final code)) return _err(status, code);
    if (r.method == 'POST' && what == 'POST ') {
      if (spaceExists) return _err(409, 'exists');
      licences.add((jsonDecode(r.body) as Map)['licence']);
      spaceExists = true;
      return _ok({});
    }
    if (r.method == 'DELETE' && what == 'DELETE ') {
      spaceExists = false;
      return _ok({});
    }
    if (!spaceExists) return _err(404, 'not_found');
    if (r.method == 'PUT') return _ok({'cursor': 0});
    if (r.method == 'POST') {
      if (pushErrors.isNotEmpty) {
        final (status, code) = pushErrors.removeAt(0);
        return _err(status, code);
      }
      return readOnly ? _err(403, 'read_only') : _ok({'cursor': 1});
    }
    if (r.method == 'GET') {
      if (pullErrors.isNotEmpty) throw pullErrors.removeAt(0);
      final since = int.parse(r.url.queryParameters['since']!);
      return _ok({
        'batches': <Object>[],
        'next': since + 5,
        'more': false,
        'readOnly': readOnly,
        'missed': missed,
      });
    }
    return _err(404, 'not_found');
  });

  http.Response _ok(Object body) => http.Response(jsonEncode(body), 200);
  http.Response _err(int status, String code) =>
      http.Response(jsonEncode({'error': code}), status);
}

/// A made-up licence, in the shape of a real one.
const _licence = 'pclic.1.made-up-payload.made-up-signature';

/// [p]'s app, with sync on in the build and [server] as the sync server.
ProviderContainer _container(
  Phone p,
  MockClient server, {
  bool premium = true,
  PremiumLicence? licence,
}) {
  final c = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(p.db),
      shareRepositoryProvider.overrideWithValue(p.repo),
      activeSpaceProvider.overrideWithValue(_kilimani),
      clockProvider.overrideWithValue(
        () => DateTime.fromMillisecondsSinceEpoch(p.now),
      ),
      groupSyncFlagProvider.overrideWithValue(true),
      premiumLicenceProvider.overrideWithValue(
        licence ??
            (premium
                ? const PremiumLicence.active('test')
                : const PremiumLicence.none()),
      ),
      groupSyncServerProvider.overrideWithValue(
        Uri.parse('https://sync.example.test'),
      ),
      groupSyncClientFactoryProvider.overrideWithValue(
        (server0, space, seed) => GroupSyncClient(
          server: server0,
          space: space,
          seed: seed,
          httpClient: server,
          nowMillis: () => p.now,
        ),
      ),
      groupSyncBackoffProvider.overrideWithValue(const [
        Duration.zero,
        Duration.zero,
        Duration.zero,
      ]),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

Future<(Phone, Phone)> _space() async {
  final me = Phone('Achieng');
  final jane = Phone('Jane Wairimu');
  await share(me, {jane: ShareRole.member});
  return (me, jane);
}

void main() {
  test('the pull cursor is kept per space in the database', () async {
    final p = Phone('Achieng');
    final store = SettingsSyncCursorStore(DriftAppSettingsRepository(p.db));
    expect(await store.read('a'), 0);
    await store.write('a', 42);
    await store.write('b', 7);
    // A new store on the same database, as after a restart.
    final again = SettingsSyncCursorStore(DriftAppSettingsRepository(p.db));
    expect(await again.read('a'), 42);
    expect(await again.read('b'), 7);
    await again.clear('a');
    expect(await again.read('a'), 0);
    // Whatever number the server gives, up to the largest a phone holds
    // exactly, comes back as it was.
    await again.write('a', 9007199254740991);
    expect(await store.read('a'), 9007199254740991);
  });

  test('files that wait are kept per space in the database', () async {
    final p = Phone('Achieng');
    final store = SettingsSyncCursorStore(DriftAppSettingsRepository(p.db));
    expect(await store.waiting('a'), isEmpty);
    final file = randomBytes(700);
    await store.keepWaiting('a', [
      WaitingFile(id: 'batch-1', from: 'a-key', since: 42, file: file),
    ]);
    final again = SettingsSyncCursorStore(DriftAppSettingsRepository(p.db));
    final kept = (await again.waiting('a')).single;
    expect((kept.id, kept.from, kept.since), ('batch-1', 'a-key', 42));
    expect(kept.file, file);
    expect(await again.waiting('b'), isEmpty);
    // The cursor starting again leaves them: they are tried when sync is
    // back.
    await again.clear('a');
    expect(await again.waiting('a'), hasLength(1));
    await again.keepWaiting('a', const []);
    expect(await store.waiting('a'), isEmpty);
  });

  test(
    'a new shared space is off, and does not sync, until turned on',
    () async {
      final (me, _) = await _space();
      final server = ScriptedServer();
      final c = _container(me, server.client);
      final view = await c.read(groupSyncProvider.future);
      expect(view.phase, GroupSyncPhase.off);
      expect(view.owner, isTrue);
      await c.read(groupSyncProvider.notifier).sync();
      expect(server.calls, isEmpty);
    },
  );

  test('sync is hidden when the build flag is off', () async {
    final (me, _) = await _space();
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(me.db),
        shareRepositoryProvider.overrideWithValue(me.repo),
        groupSyncFlagProvider.overrideWithValue(false),
      ],
    );
    addTearDown(c.dispose);
    expect(
      (await c.read(groupSyncProvider.future)).phase,
      GroupSyncPhase.hidden,
    );
  });

  test('turning on needs Premium', () async {
    final (me, _) = await _space();
    final server = ScriptedServer();
    final c = _container(me, server.client, premium: false);
    await c.read(groupSyncProvider.future);
    expect(
      await c.read(groupSyncProvider.notifier).turnOn(),
      TurnOnResult.needsPremium,
    );
    expect(server.calls, isEmpty);
    expect((await c.read(groupSyncProvider.future)).phase, GroupSyncPhase.off);
  });

  test(
    'the owner turns it on; it syncs, and the switch and cursor persist',
    () async {
      final (me, _) = await _space();
      final server = ScriptedServer();
      final c = _container(me, server.client);
      await c.read(groupSyncProvider.future);
      expect(
        await c.read(groupSyncProvider.notifier).turnOn(),
        TurnOnResult.on,
      );
      expect(server.calls.first, 'POST ');
      expect(server.calls, contains('GET batches'));
      final view = await c.read(groupSyncProvider.future);
      expect(view.phase, GroupSyncPhase.upToDate);
      expect(view.lastSyncAt, DateTime.fromMillisecondsSinceEpoch(me.now));

      // After a restart: still on, and the pull carries on from its cursor.
      final again = _container(me, server.client);
      expect(
        (await again.read(groupSyncProvider.future)).phase,
        GroupSyncPhase.upToDate,
      );
      final s = (await me.repo.state())!;
      final cursors = SettingsSyncCursorStore(
        DriftAppSettingsRepository(me.db),
      );
      expect(await cursors.read(s.spaceShareId), 5);
      await again.read(groupSyncProvider.notifier).sync();
      expect(await cursors.read(s.spaceShareId), 10);

      // Off: the server forgets the space and the cursor starts again.
      await again.read(groupSyncProvider.notifier).turnOff();
      expect(server.spaceExists, isFalse);
      expect(await cursors.read(s.spaceShareId), 0);
      expect(
        (await again.read(groupSyncProvider.future)).phase,
        GroupSyncPhase.off,
      );
    },
  );

  test('only the owner controls sync; a member sees its status', () async {
    final (me, jane) = await _space();
    final server = ScriptedServer();
    final janes = _container(jane, server.client);
    var view = await janes.read(groupSyncProvider.future);
    expect(view.owner, isFalse);
    expect(view.phase, GroupSyncPhase.off);
    expect(
      await janes.read(groupSyncProvider.notifier).turnOn(),
      TurnOnResult.failed,
    );
    expect(server.spaceExists, isFalse);

    // Before the owner turns it on, the member's sync finds no space.
    await janes.read(groupSyncProvider.notifier).sync();
    expect(
      (await janes.read(groupSyncProvider.future)).phase,
      GroupSyncPhase.off,
    );

    await _container(
      me,
      server.client,
    ).read(groupSyncProvider.notifier).turnOn();
    await janes.read(groupSyncProvider.notifier).sync();
    view = await janes.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.upToDate);
    // A member cannot turn it off for everyone.
    await janes.read(groupSyncProvider.notifier).turnOff();
    expect(server.spaceExists, isTrue);
  });

  test("one way once the owner's Premium ends", () async {
    final (me, jane) = await _space();
    final server = ScriptedServer();
    await _container(
      me,
      server.client,
    ).read(groupSyncProvider.notifier).turnOn();
    server.readOnly = true;
    final cash = await jane.account('Cash box');
    await jane.spend(cash, 'Naivas', 2300);
    final janes = _container(jane, server.client);
    await janes.read(groupSyncProvider.notifier).sync();
    final view = await janes.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.receivingOnly);
    expect(view.ownerName, 'Achieng');
    expect(view.toSend, greaterThan(0));
    // Pulling still went on.
    expect(server.calls.where((c) => c == 'GET batches'), isNotEmpty);
  });

  test('a lost connection is tried again with backoff', () async {
    final (me, _) = await _space();
    final server = ScriptedServer();
    final c = _container(me, server.client);
    await c.read(groupSyncProvider.notifier).turnOn();
    server.pullErrors.addAll([
      const SocketException('down'),
      const SocketException('down'),
    ]);
    await c.read(groupSyncProvider.notifier).sync();
    expect(
      (await c.read(groupSyncProvider.future)).phase,
      GroupSyncPhase.upToDate,
    );

    // Still down after every try: waiting, not an error.
    server.pullErrors.addAll(List.filled(4, const SocketException('down')));
    await c.read(groupSyncProvider.notifier).sync();
    expect(
      (await c.read(groupSyncProvider.future)).phase,
      GroupSyncPhase.offline,
    );
  });

  test('a certificate the pinned client refuses waits like a lost '
      'connection', () async {
    final (me, _) = await _space();
    final server = ScriptedServer();
    final c = _container(me, server.client);
    await c.read(groupSyncProvider.notifier).turnOn();
    server.pullErrors.addAll(
      List.filled(4, const CertificatePinningException('not a pinned host')),
    );
    await c.read(groupSyncProvider.notifier).sync();
    final view = await c.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.offline);
    expect(server.pullErrors, isEmpty);
  });

  group('quotas on the server (decision 0038)', () {
    test(
      'too many spaces on turning on: still off, as without Premium',
      () async {
        final (me, _) = await _space();
        final server = ScriptedServer()..refuse = (409, 'too_many_spaces');
        final c = _container(me, server.client);
        await c.read(groupSyncProvider.future);
        expect(
          await c.read(groupSyncProvider.notifier).turnOn(),
          TurnOnResult.tooManySpaces,
        );
        expect(server.calls, ['POST ']);
        expect(
          (await c.read(groupSyncProvider.future)).phase,
          GroupSyncPhase.off,
        );
        final saved = await GroupSyncSettings.read(
          DriftAppSettingsRepository(me.db),
        );
        expect((saved.on, saved.problem), (false, null));
      },
    );

    test('a busy server is waited for, not an error', () async {
      final (me, _) = await _space();
      final server = ScriptedServer();
      final c = _container(me, server.client);
      await c.read(groupSyncProvider.notifier).turnOn();
      server
        ..calls.clear()
        ..refuse = (503, 'busy');
      await c.read(groupSyncProvider.notifier).sync();
      final view = await c.read(groupSyncProvider.future);
      expect((view.phase, view.problem), (GroupSyncPhase.offline, 'busy'));
      // Tried again, as for any passing problem.
      expect(server.calls.where((c) => c == 'GET batches'), hasLength(4));
    });

    test('a full space is a problem said plainly; pulling went on', () async {
      final (me, _) = await _space();
      final server = ScriptedServer();
      final c = _container(me, server.client);
      await c.read(groupSyncProvider.notifier).turnOn();
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      server
        ..calls.clear()
        ..pushErrors.add((409, 'storage_full'));
      await c.read(groupSyncProvider.notifier).sync();
      final view = await c.read(groupSyncProvider.future);
      expect(
        (view.phase, view.problem),
        (GroupSyncPhase.error, 'storage_full'),
      );
      expect(server.calls, containsAllInOrder(['GET batches', 'POST batches']));
      expect(view.toSend, greaterThan(0));
    });

    test('dropped updates are said until the person has seen it', () async {
      final (me, jane) = await _space();
      final server = ScriptedServer();
      await _container(
        me,
        server.client,
      ).read(groupSyncProvider.notifier).turnOn();
      final janes = _container(jane, server.client);
      server.missed = true;
      await janes.read(groupSyncProvider.notifier).sync();
      var view = await janes.read(groupSyncProvider.future);
      expect((view.phase, view.missed), (GroupSyncPhase.upToDate, true));

      // The server says it once; the phone keeps it.
      server.missed = false;
      await janes.read(groupSyncProvider.notifier).sync();
      expect((await janes.read(groupSyncProvider.future)).missed, isTrue);

      await janes.read(groupSyncProvider.notifier).dismissMissed();
      expect((await janes.read(groupSyncProvider.future)).missed, isFalse);
      view = await _container(
        jane,
        server.client,
      ).read(groupSyncProvider.future);
      expect(view.missed, isFalse);
    });

    test(
      'sending a member everything again sends the whole space now',
      () async {
        final (me, jane) = await _space();
        final server = ScriptedServer();
        final c = _container(me, server.client);
        await c.read(groupSyncProvider.notifier).turnOn();
        await me.spend(await me.account('Cash box'), 'Rent', 25000);
        await c.read(groupSyncProvider.notifier).sync();
        final janeId = (await me.repo.members()).values
            .firstWhere((m) => m.name == 'Jane Wairimu')
            .id;
        Future<int> sentUpTo() async => (await me.repo.peers())
            .firstWhere((p) => p.memberId == janeId)
            .sentUpTo;
        final sent = await sentUpTo();
        expect(sent, greaterThan(0));
        // Nothing new: the next sync sends nothing.
        server.calls.clear();
        await c.read(groupSyncProvider.notifier).sync();
        expect(server.calls, isNot(contains('POST batches')));

        await c.read(groupSyncProvider.notifier).sendEverythingAgain(janeId);
        await c.read(groupSyncProvider.notifier).sync();
        expect(server.calls.where((c) => c == 'POST batches'), hasLength(1));
        expect(await sentUpTo(), sent);
      },
    );
  });

  test('a refusal is a problem with its reason, not retried', () async {
    final (me, _) = await _space();
    final server = ScriptedServer();
    final c = _container(me, server.client);
    await c.read(groupSyncProvider.notifier).turnOn();
    server
      ..calls.clear()
      ..refuse = (401, 'unauthorized');
    await c.read(groupSyncProvider.notifier).sync();
    final view = await c.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.error);
    expect(view.problem, 'unauthorized');
    expect(server.calls, hasLength(1));
  });

  group('the licence a build holds', () {
    test('is none while sync is off in the build, whatever else is set', () {
      final l = premiumLicenceOf(
        syncEnabled: false,
        licence: _licence,
        devPremium: true,
      );
      expect(l.active, isFalse);
      expect(l.token, isNull);
    });

    test('is the one in GROUP_SYNC_LICENCE when set', () {
      for (final devPremium in [false, true]) {
        final l = premiumLicenceOf(
          syncEnabled: true,
          licence: ' $_licence\n',
          devPremium: devPremium,
        );
        expect(l.active, isTrue);
        expect(l.token, _licence);
      }
    });

    test('is the pretend one with GROUP_SYNC_DEV_PREMIUM alone', () {
      final l = premiumLicenceOf(
        syncEnabled: true,
        licence: '',
        devPremium: true,
      );
      expect(l.active, isTrue);
      expect(l.token, 'dev');
    });

    test('is none with neither, as in this build', () {
      expect(
        premiumLicenceOf(
          syncEnabled: true,
          licence: '',
          devPremium: false,
        ).active,
        isFalse,
      );
      final c = ProviderContainer();
      addTearDown(c.dispose);
      expect(c.read(premiumLicenceProvider).active, isFalse);
    });

    test('goes to the server when the owner turns sync on, and is neither '
        'shown nor kept', () async {
      final (me, _) = await _space();
      final server = ScriptedServer();
      final licence = premiumLicenceOf(
        syncEnabled: true,
        licence: _licence,
        devPremium: false,
      );
      final c = _container(me, server.client, licence: licence);
      await c.read(groupSyncProvider.future);
      expect(
        await c.read(groupSyncProvider.notifier).turnOn(),
        TurnOnResult.on,
      );
      expect(server.licences, [_licence]);

      expect('$licence', isNot(contains('pclic')));
      final view = await c.read(groupSyncProvider.future);
      expect('${view.problem}${view.ownerName}', isNot(contains('pclic')));
      final rows = await me.db.select(me.db.appSettings).get();
      expect(rows, isNotEmpty);
      for (final row in rows) {
        expect(row.value, isNot(contains('pclic')));
      }
    });

    test('is refused by the server when it is only the pretend one: the '
        'owner is told sync needs Premium', () async {
      final (me, _) = await _space();
      final server = ScriptedServer()..refuse = (402, 'licence_malformed');
      final c = _container(
        me,
        server.client,
        licence: premiumLicenceOf(
          syncEnabled: true,
          licence: '',
          devPremium: true,
        ),
      );
      await c.read(groupSyncProvider.future);
      expect(
        await c.read(groupSyncProvider.notifier).turnOn(),
        TurnOnResult.needsPremium,
      );
    });
  });

  group("a space whose licence has run out, on the owner's phone", () {
    test('is renewed during sync when the phone holds a licence', () async {
      final (me, jane) = await _space();
      final server = FakeSyncServer()..licences.add(_licence);
      final c = _container(
        me,
        server.client,
        licence: const PremiumLicence.active(_licence),
      );
      await c.read(groupSyncProvider.notifier).turnOn();
      expect(
        (await c.read(groupSyncProvider.future)).phase,
        GroupSyncPhase.upToDate,
      );
      final sent = server.batches.length;

      server
        ..readOnly = true
        ..calls.clear();
      me.now += 1000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await c.read(groupSyncProvider.notifier).sync();
      final view = await c.read(groupSyncProvider.future);
      expect(view.phase, GroupSyncPhase.upToDate);
      expect(view.problem, isNull);
      expect(server.readOnly, isFalse);
      expect(server.calls.where((c) => c == 'PUT licence'), hasLength(1));
      // What waited went out to Jane.
      expect(server.batches, hasLength(sent + 1));
      expect(jane.name, 'Jane Wairimu');
    });

    test("stays receiving only when the phone's licence has run out "
        'too', () async {
      final (me, _) = await _space();
      final server = FakeSyncServer();
      final c = _container(
        me,
        server.client,
        licence: const PremiumLicence.active(_licence),
      );
      await c.read(groupSyncProvider.notifier).turnOn();
      server
        ..readOnly = true
        ..calls.clear();
      me.now += 1000;
      await me.spend(await me.account('Cash box'), 'Rent', 25000);
      await c.read(groupSyncProvider.notifier).sync();
      final view = await c.read(groupSyncProvider.future);
      expect(view.phase, GroupSyncPhase.receivingOnly);
      expect(view.problem, isNull);
      expect(view.toSend, greaterThan(0));
      // Asked once, not again and again.
      expect(server.calls.where((c) => c == 'PUT licence'), hasLength(1));
    });

    test('still syncs when it cannot take a new member', () async {
      final (me, jane) = await _space();
      final server = FakeSyncServer();
      final c = _container(me, server.client);
      await c.read(groupSyncProvider.notifier).turnOn();
      final janes = _container(jane, server.client);
      await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
      await janes.read(groupSyncProvider.notifier).sync();
      expect(await me.payees(), isEmpty);

      // Premium ends, and the owner adds Brian.
      server.readOnly = true;
      me.now += 1000;
      await share(me, {Phone('Brian'): ShareRole.member});
      await c.read(groupSyncProvider.notifier).sync();
      final view = await c.read(groupSyncProvider.future);
      expect(view.phase, GroupSyncPhase.receivingOnly);
      expect(view.problem, isNull);
      expect(await me.payees(), ['Naivas']);
    });
  });

  test('a push the server gave up waiting for (408) is tried again, and '
      'then waits like a lost connection', () async {
    final (me, _) = await _space();
    final server = ScriptedServer();
    final c = _container(me, server.client);
    await c.read(groupSyncProvider.notifier).turnOn();
    final cash = await me.account('Cash box');

    me.now += 1000;
    await me.spend(cash, 'Rent', 25000);
    server
      ..calls.clear()
      ..pushErrors.addAll([(408, 'too_slow'), (408, 'too_slow')]);
    await c.read(groupSyncProvider.notifier).sync();
    expect(
      (await c.read(groupSyncProvider.future)).phase,
      GroupSyncPhase.upToDate,
    );
    expect(server.calls.where((c) => c == 'POST batches'), hasLength(3));

    // Still too slow after every try: waiting, not an error.
    me.now += 1000;
    await me.spend(cash, 'Water', 800);
    server.pushErrors.addAll(List.filled(4, (408, 'too_slow')));
    await c.read(groupSyncProvider.notifier).sync();
    final view = await c.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.offline);
    expect(view.problem, 'too_slow');
    expect(server.pushErrors, isEmpty);
  });

  test('a refused push is a problem, but what came in is in', () async {
    final (me, jane) = await _space();
    final server = FakeSyncServer();
    final c = _container(me, server.client);
    await c.read(groupSyncProvider.notifier).turnOn();
    final janes = _container(jane, server.client);
    await janes.read(groupSyncProvider.notifier).sync();

    me.now += 1000;
    await me.spend(await me.account('Cash box'), 'Rent', 25000);
    await c.read(groupSyncProvider.notifier).sync();
    // Jane's phone has something to send, and the server will not take it.
    final key = GroupSyncClient.keyOf(
      (await jane.repo.members())[await jane.id]!.signKey!,
    );
    server.instead = (r) => r.method == 'POST' && r.headers['x-pc-key'] == key
        ? syncError(409, 'batch_id_taken')
        : null;
    jane.now += 2000;
    await jane.spend(await jane.account('Jane cash'), 'Naivas', 2340);
    await janes.read(groupSyncProvider.notifier).sync();
    final view = await janes.read(groupSyncProvider.future);
    expect(view.phase, GroupSyncPhase.error);
    expect(view.problem, 'batch_id_taken');
    expect(await jane.payees(), ['Naivas', 'Rent']);
  });

  group('the client sync uses', () {
    late HttpServer own;
    late HttpServer other;
    final asked = <String>[];

    Future<void> answer(HttpServer server) async {
      server.listen((request) async {
        asked.add('${request.requestedUri.scheme} ${request.uri.path}');
        request.response.write(jsonEncode({'batches': <Object>[], 'next': 7}));
        await request.response.close();
      }, onError: (_) {});
    }

    setUp(() async {
      asked.clear();
      // Our own backend, with a certificate from the test root, and a
      // test server somebody named with GROUP_SYNC_URL, on plain http.
      own = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        serverContext(),
      );
      other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      await answer(own);
      await answer(other);
    });
    tearDown(() async {
      await own.close(force: true);
      await other.close(force: true);
    });

    GroupSyncClientFactory factory(List<String> roots) {
      final c = ProviderContainer(
        overrides: [
          serverBaseUrlProvider.overrideWithValue(
            Uri.parse('https://127.0.0.1:${own.port}'),
          ),
          httpClientFactoryProvider.overrideWithValue(
            HttpClientFactory(
              TrustedRoots.parse(hosts: '127.0.0.1', roots: roots.join(',')),
            ),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c.read(groupSyncClientFactoryProvider);
    }

    test('is the pinned one for our own server', () async {
      // Only the pins trust the test root: the phone's own authorities do
      // not, so a plain client could not connect.
      final client = factory([testRootDer, otherRootsDer[0]])(
        Uri.parse('https://127.0.0.1:${own.port}'),
        'a-made-up-space-id',
        randomBytes(32),
      );
      addTearDown(client.close);
      expect((await client.pull(0)).next, 7);
      expect(asked, ['https /v1/spaces/a-made-up-space-id/batches']);
    });

    test('refuses our own server under a certificate from elsewhere, '
        'before sending anything', () async {
      final client = factory(otherRootsDer)(
        Uri.parse('https://127.0.0.1:${own.port}'),
        'a-made-up-space-id',
        randomBytes(32),
      );
      addTearDown(client.close);
      // To the app that is no connection, as for sign-in and the vault.
      await expectLater(client.pull(0), throwsA(predicate(isConnectionError)));
      expect(asked, isEmpty);
    });

    test('is the plain one for a server named with GROUP_SYNC_URL', () async {
      // The pinned client would refuse it: plain http, to no pinned host.
      final client = factory([testRootDer, otherRootsDer[0]])(
        Uri.parse('http://127.0.0.1:${other.port}'),
        'a-made-up-space-id',
        randomBytes(32),
      );
      addTearDown(client.close);
      expect((await client.pull(0)).next, 7);
      expect(asked, ['http /v1/spaces/a-made-up-space-id/batches']);
    });

    test('knows our own server by scheme, host and port', () {
      final own = Uri.parse('https://api.example.test');
      expect(isOwnServer(Uri.parse('https://api.example.test'), own), isTrue);
      expect(isOwnServer(Uri.parse('https://sync.example.test'), own), isFalse);
      expect(isOwnServer(Uri.parse('http://api.example.test'), own), isFalse);
      expect(
        isOwnServer(Uri.parse('https://api.example.test:8443'), own),
        isFalse,
      );
      expect(isOwnServer(Uri.parse('https://api.example.test'), null), isFalse);
    });
  });
}
