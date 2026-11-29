// A signed-in session through what an app update does to it: the session
// JSON an older version wrote, read by a newer one, the app stopped in the
// middle of a renewal, a cold start where everything asks for a token at
// once, and a first renewal that fails. Only the server saying the session
// is over, or the person signing out, may sign the phone out.
//
// The server here is the fake in fake_auth.dart, which follows the rules of
// the real one, and the storage is in memory or the plugin's test mock (a
// Dart map): these test the app's side, not Keystore or the server.
//
// These use only what the app had before renewals could be asked again, so
// they also run against an older version of it.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/features/auth/application/auth_controller.dart';
import 'package:pesaclarity/src/features/auth/data/auth_api.dart';
import 'package:pesaclarity/src/features/auth/data/http_auth_api.dart';
import 'package:pesaclarity/src/features/auth/data/json_transport.dart';
import 'package:pesaclarity/src/features/auth/data/session_store.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';

import '../../helpers/fake_auth.dart';

/// The key every release has kept the session under.
const _sessionKey = 'pesaclarity.auth.session.v1';

/// The session exactly as 0.2.0 to 0.5.2 wrote it (`StoredSession.toJson`
/// at those tags): no time of the last renewal.
final _savedBy050 = jsonEncode({
  'refreshToken': 'refresh-made-up-0001',
  'accountId': 'account-test-1',
  'deviceId': 'device-test-1',
  'method': 'email',
  'contact': 'wanjiru@example.com',
  'displayName': null,
});

/// As 0.5.3 to 0.5.13 wrote it: with the time of the last renewal.
final _savedBy053 = jsonEncode({
  'refreshToken': 'refresh-made-up-0001',
  'accountId': 'account-test-1',
  'deviceId': 'device-test-1',
  'method': 'google',
  'contact': null,
  'displayName': 'Wanjiru',
  'refreshedAt': '2026-11-27T06:00:00.000Z',
});

/// A store that cannot be read while [unreadable] is set.
class _LockedStore extends InMemorySessionStore {
  _LockedStore(super.session);

  bool unreadable = true;

  @override
  Future<StoredSession?> read() async {
    if (unreadable) throw StateError('keystore not ready');
    return super.read();
  }
}

/// Answers every request with [status].
class _Status implements JsonTransport {
  const _Status(this.status);

  final int status;

  @override
  Future<JsonResponse> send(
    String method,
    Uri url, {
    Object? body,
    String? bearer,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async => JsonResponse(status, const {'detail': 'made up'});
}

void main() {
  late FakeAuthApi server;
  late InMemorySessionStore store;

  /// The time, as the server keeps it.
  late DateTime now;

  /// How far the phone's clock is off.
  late Duration phoneClockOff;

  setUp(() {
    now = DateTime.utc(2026, 11, 28, 9);
    phoneClockOff = Duration.zero;
    server = FakeAuthApi(clock: () => now);
    store = InMemorySessionStore();
  });

  /// One run of the app: what is in memory is new, what is saved stays.
  ProviderContainer open({AuthApi? api, SessionStore? sessions}) {
    final container = ProviderContainer(
      overrides: [
        authApiProvider.overrideWithValue(api ?? server),
        sessionStoreProvider.overrideWithValue(sessions ?? store),
        deviceNameSourceProvider.overrideWithValue(
          const FakeDeviceNameSource(),
        ),
        clockProvider.overrideWithValue(() => now.add(phoneClockOff)),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> signIn() async {
    final container = open();
    await container.read(authControllerProvider.future);
    final auth = container.read(authControllerProvider.notifier);
    final challenge = await auth.startEmailSignIn('wanjiru@example.com');
    await auth.verifyEmailCode(challenge, '123456');
    await Future<void>.delayed(Duration.zero);
    container.dispose();
  }

  /// What is saved after a renewal that got no answer: the same tokens (and
  /// the time of the failure, which an older version does not keep).
  void expectTokensKept(StoredSession? saved) {
    expect(store.session?.refreshToken, saved!.refreshToken);
    expect(store.session?.accountId, saved.accountId);
  }

  /// Opens the app again and lets it renew: signed in, and still working?
  Future<void> expectSignedIn() async {
    final container = open();
    expect(
      await container.read(authControllerProvider.future),
      isNotNull,
      reason: 'the saved session is gone',
    );
    final auth = container.read(authControllerProvider.notifier);
    await auth.revalidate();
    expect(
      container.read(authControllerProvider).value,
      isNotNull,
      reason: 'signed out on the next start',
    );
    expect(store.session, isNotNull);
    expect(await auth.accessToken(), isNotNull);
    expect(server.revoked, isEmpty, reason: 'taken for a stolen token');
    container.dispose();
  }

  // The JSON format only: the plugin's test mock is a Dart map, so whether
  // Keystore or the Keychain keep the entry across an update is not tested
  // here (see the pull request for how that was ruled out).
  group('the session JSON an older version wrote', () {
    Future<StoredSession?> readWithThisVersion(String saved) {
      FlutterSecureStorage.setMockInitialValues({_sessionKey: saved});
      return SecureSessionStore().read();
    }

    test('0.2.0 to 0.5.2 JSON (no renewal time) is read as it was', () async {
      final session = (await readWithThisVersion(_savedBy050))!;

      expect(session.refreshToken, 'refresh-made-up-0001');
      expect(session.accountId, 'account-test-1');
      expect(session.deviceId, 'device-test-1');
      expect(session.method, SignInMethod.email);
      expect(session.contact, 'wanjiru@example.com');
      expect(session.refreshedAt, isNull);
    });

    test('0.5.3 to 0.5.13 JSON (with the renewal time) is read as it '
        'was', () async {
      final session = (await readWithThisVersion(_savedBy053))!;

      expect(session.refreshToken, 'refresh-made-up-0001');
      expect(session.method, SignInMethod.google);
      expect(session.displayName, 'Wanjiru');
      expect(session.refreshedAt, DateTime.utc(2026, 11, 27, 6));
    });

    for (final MapEntry(key: version, value: saved) in {
      '0.5.0': _savedBy050,
      '0.5.13': _savedBy053,
    }.entries) {
      test('from $version JSON: the update starts signed in and stays '
          'so', () async {
        FlutterSecureStorage.setMockInitialValues({_sessionKey: saved});
        final secure = SecureSessionStore();
        server.knowSession('refresh-made-up-0001', 'device-test-1');

        final container = open(sessions: secure);
        final session = await container.read(authControllerProvider.future);
        expect(session?.accountId, 'account-test-1');
        final auth = container.read(authControllerProvider.notifier);
        await auth.revalidate();
        expect(await auth.accessToken(), isNotNull);
        container.dispose();

        // What it saves keeps every field the older versions read, so
        // going back a version reads it too.
        final raw = await const FlutterSecureStorage().read(key: _sessionKey);
        final json = jsonDecode(raw!) as Map<String, Object?>;
        final before = jsonDecode(saved) as Map<String, Object?>;
        expect(json['refreshToken'], isNot('refresh-made-up-0001'));
        for (final field in ['accountId', 'deviceId', 'method', 'contact']) {
          expect(json[field], before[field], reason: field);
        }

        // And the next start of the new version is signed in again.
        final again = open(sessions: secure);
        expect(await again.read(authControllerProvider.future), isNotNull);
        await again.read(authControllerProvider.notifier).revalidate();
        expect(again.read(authControllerProvider).value, isNotNull);
        expect(server.revoked, isEmpty);
      });
    }
  });

  group('a renewal whose answer is lost', () {
    late LossyAuthApi network;

    setUp(() => server = network = LossyAuthApi(clock: () => now));

    test(
      'the app is closed for the update before the answer is saved',
      () async {
        await signIn();
        now = now.add(const Duration(days: 1));

        // The old version's last run: it asks, the server rotates the token,
        // and the app is gone before the answer lands.
        network.losing = LostAnswer.appClosed;
        final before = open();
        await before.read(authControllerProvider.future);
        final handled = network.handled.future;
        unawaited(before.read(authControllerProvider.notifier).revalidate());
        await handled;
        before.dispose();

        // The new version's first start.
        network.losing = null;
        await expectSignedIn();
      },
    );

    test('the answer comes after the app stopped waiting', () async {
      await signIn();
      now = now.add(const Duration(days: 1));

      network.losing = LostAnswer.timedOut;
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      await auth.revalidate();
      expect(container.read(authControllerProvider).value, isNotNull);

      // Nothing in the same run asks again at once, so lost answers in a
      // row cannot use up the server's repeats.
      network.losing = null;
      network.calls.clear();
      now = now.add(const Duration(minutes: 10));
      await auth.revalidate();
      await expectLater(auth.accessToken(), throwsA(isA<AuthFailure>()));
      expect(network.calls, isEmpty);

      // It tries again once the wait after a failed renewal is over.
      now = now.add(const Duration(minutes: 15));
      expect(await auth.accessToken(), isNotNull);
      expect(container.read(authControllerProvider).value, isNotNull);
      expect(server.revoked, isEmpty, reason: 'taken for a stolen token');
      container.dispose();

      await expectSignedIn();
    });

    test(
      'the answer arrives but the app is killed before it is on disk',
      () async {
        final forgetful = ForgetfulSessionStore();
        store = forgetful;
        await signIn();
        now = now.add(const Duration(days: 1));

        forgetful.losingWrites = true;
        final before = open();
        await before.read(authControllerProvider.future);
        await before.read(authControllerProvider.notifier).revalidate();
        before.dispose();

        forgetful.losingWrites = false;
        await expectSignedIn();
      },
    );

    test('lost answers at every return to the app within an hour do not use '
        'up the repeats', () async {
      await signIn();
      now = now.add(const Duration(hours: 5));
      network.losing = LostAnswer.timedOut;
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      network.calls.clear();
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(minutes: 10)); // the person comes back
        await auth.revalidate();
        expect(container.read(authControllerProvider).value, isNotNull);
      }

      network.losing = null;
      now = now.add(const Duration(minutes: 10));
      await auth.revalidate();

      // At most one try every 15 minutes: the server answered three times
      // again, which its limit allows.
      expect(network.calls.where((call) => call == 'refresh'), hasLength(4));
      expect(network.events, List.filled(3, 'refresh_repeated'));
      expect(container.read(authControllerProvider).value, isNotNull);
      expect(server.revoked, isEmpty, reason: 'taken for a stolen token');
    });

    // The wait after a failed renewal is kept with the session, so an app
    // started again and again within it (closed and opened, killed by the
    // system) does not ask at every start. Lost answers further apart each
    // get a try, and more of those in a row than the server repeats still
    // sign out (below).
    test('lost answers at starts in a row do not use up the repeats', () async {
      await signIn();
      now = now.add(const Duration(hours: 5)); // a renewal is due
      network.losing = LostAnswer.timedOut;
      for (var start = 0; start < 4; start++) {
        final container = open();
        await container.read(authControllerProvider.future);
        await container.read(authControllerProvider.notifier).revalidate();
        expect(container.read(authControllerProvider).value, isNotNull);
        container.dispose();
        now = now.add(const Duration(minutes: 5)); // opened again
      }

      network.losing = null;
      now = now.add(const Duration(minutes: 15));
      await expectSignedIn();
      // The first start asked, and the one once the wait was over; then
      // the start online asked again.
      expect(network.calls.where((call) => call == 'refresh'), hasLength(3));
      expect(network.events, List.filled(2, 'refresh_repeated'));
    });

    // What the update to this version cannot change: the version updated
    // from named no next token, so a renewal it lost cannot be asked again.
    test('from 0.5.13, a renewal lost by the version updated from still '
        'signs out', () async {
      store = InMemorySessionStore(
        StoredSession(
          refreshToken: 'refresh-made-up-0001',
          accountId: 'account-test-1',
          deviceId: 'device-test-1',
          refreshedAt: now.subtract(const Duration(days: 1)),
        ),
      );
      server.knowSession('refresh-made-up-0001', 'device-test-1');
      // 0.5.13's last renewal: the server rotated, the answer was lost.
      await server.refresh('refresh-made-up-0001');

      final container = open();
      await container.read(authControllerProvider.future);
      await container.read(authControllerProvider.notifier).revalidate();

      expect(container.read(authControllerProvider).value, isNull);
      expect(server.events, ['refresh_reuse']);
    });

    test('several answers in a row are lost', () async {
      await signIn();
      network.losing = LostAnswer.timedOut;
      for (var day = 0; day < 3; day++) {
        now = now.add(const Duration(days: 1));
        final container = open();
        await container.read(authControllerProvider.future);
        await container.read(authControllerProvider.notifier).revalidate();
        expect(container.read(authControllerProvider).value, isNotNull);
        container.dispose();
      }

      network.losing = null;
      now = now.add(const Duration(days: 1));
      await expectSignedIn();
      expect(server.unusedRefreshTokens, hasLength(1));
    });
  });

  group('the first start after an update', () {
    test('everything asking at once makes one renewal', () async {
      await signIn();
      now = now.add(const Duration(days: 1));
      server.calls.clear();

      final container = open();
      final auth = container.read(authControllerProvider.notifier);
      // The lock gate rebuilds the app's tree as it opens, so the renewal
      // is asked for more than once, while backups ask for a token.
      final early = [auth.revalidate(), auth.accessToken(), auth.revalidate()];
      await container.read(authControllerProvider.future);
      await Future.wait([
        ...early,
        auth.devices(),
        auth.revalidate(),
        auth.accessToken(),
      ]);

      expect(server.calls.where((call) => call == 'refresh'), hasLength(1));
      expect(server.revoked, isEmpty);
      expect(container.read(authControllerProvider).value, isNotNull);
    });

    test('no connection yet at the first start keeps the session', () async {
      await signIn();
      now = now.add(const Duration(days: 1));
      final saved = store.session;

      server.offline = true;
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      await auth.revalidate();
      await expectLater(auth.accessToken(), throwsA(isA<AuthFailure>()));
      expect(container.read(authControllerProvider).value, isNotNull);
      expectTokensKept(saved);
      container.dispose();

      // The next start once the wait after a failed renewal is over.
      server.offline = false;
      now = now.add(const Duration(minutes: 15));
      await expectSignedIn();
    });

    // A server restarting or deploying, a proxy in the way, a request the
    // server could not read: none of these says the session is over.
    for (final status in [404, 408, 422, 429, 500, 502, 503, 504]) {
      test('a first renewal answered $status keeps the session', () async {
        await signIn();
        now = now.add(const Duration(days: 1));
        final saved = store.session;

        final failing = open(
          api: HttpAuthApi(
            baseUrl: Uri.parse('https://api.pesaclarity.test'),
            transport: _Status(status),
          ),
        );
        await failing.read(authControllerProvider.future);
        final auth = failing.read(authControllerProvider.notifier);
        await auth.revalidate();
        await expectLater(auth.accessToken(), throwsA(isA<AuthFailure>()));

        expect(failing.read(authControllerProvider).value, isNotNull);
        expectTokensKept(saved);
        failing.dispose();

        now = now.add(const Duration(minutes: 15));
        await expectSignedIn();
      });
    }

    // The phone's clock only decides when to renew, never whether the
    // session is good, or whether a lost answer is answered again: the
    // server's own clock says that.
    for (final MapEntry(key: name, value: jump) in {
      'set back a year': const Duration(days: -365),
      'set a year ahead': const Duration(days: 365),
    }.entries) {
      test('a phone clock $name keeps the session, a lost answer '
          'included', () async {
        final network = LossyAuthApi(clock: () => now);
        server = network;
        await signIn();
        now = now.add(const Duration(days: 1));
        phoneClockOff = jump;

        network.losing = LostAnswer.timedOut;
        final lost = open();
        await lost.read(authControllerProvider.future);
        await lost.read(authControllerProvider.notifier).revalidate();
        lost.dispose();
        expect(network.calls.last, 'refresh');

        network.losing = null;
        now = now.add(const Duration(minutes: 15));
        await expectSignedIn();
        expect(network.events, ['refresh_repeated']);
      });
    }

    // A store that throws, standing in for the platform's: the iOS
    // Keychain while the phone is locked, and Android's plugin with
    // resetOnError: false. With that option's default, true, the plugin
    // deletes what it cannot decrypt and returns null instead, which reads
    // as signed out and is not read again.
    test('a store that throws at the start: read again, not signed '
        'out', () async {
      await signIn();
      final locked = _LockedStore(store.session);
      now = now.add(const Duration(days: 1));

      final container = open(sessions: locked);
      expect(await container.read(authControllerProvider.future), isNull);
      final auth = container.read(authControllerProvider.notifier);
      await auth.revalidate();
      expect(locked.session, isNotNull, reason: 'nothing was thrown away');
      expect(server.calls.last, isNot('refresh'));

      // Readable by the time the person comes back to the app.
      locked.unreadable = false;
      await auth.revalidate();

      expect(container.read(authControllerProvider).value, isNotNull);
      expect(await auth.accessToken(), isNotNull);
      expect(server.revoked, isEmpty);
    });

    test('a store that throws at the start: a backup that needs a token '
        'reads it again', () async {
      await signIn();
      final locked = _LockedStore(store.session);
      now = now.add(const Duration(days: 1));

      final container = open(sessions: locked);
      expect(await container.read(authControllerProvider.future), isNull);
      final auth = container.read(authControllerProvider.notifier);
      expect(await auth.accessToken(), isNull);

      locked.unreadable = false;

      expect(await auth.accessToken(), isNotNull);
      expect(container.read(authControllerProvider).value, isNotNull);
    });

    test('signed out stays signed out', () async {
      await signIn();
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      expect(await auth.signOut(), isTrue);

      await auth.revalidate();
      expect(container.read(authControllerProvider).value, isNull);
      container.dispose();

      final again = open();
      expect(await again.read(authControllerProvider.future), isNull);
    });
  });

  group('the server says the session is over', () {
    test('signed out from another phone: this one signs out', () async {
      await signIn();
      server.revoked.add(store.session!.deviceId);
      now = now.add(const Duration(days: 1));

      final container = open();
      await container.read(authControllerProvider.future);
      await container.read(authControllerProvider.notifier).revalidate();

      expect(container.read(authControllerProvider).value, isNull);
      expect(store.session, isNull);
    });

    // The refusal is the fake's rule, the server's own is tested in the
    // backend (tests/test_auth.py): this is what the app does after it.
    test('once the server has refused a copy of an older token, this phone '
        'signs out at its next renewal', () async {
      await signIn();
      final stolen = store.session!.refreshToken;
      now = now.add(const Duration(days: 1));
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      await auth.revalidate();
      expect(store.session!.refreshToken, isNot(stolen));

      // Someone else presents the old token, with a next token of theirs.
      await expectLater(
        server.refresh(
          stolen,
          nextRefreshToken: 'made-up-thief-next-token-0001-xxxxxxxxxxxxxxx',
        ),
        throwsA(isA<AuthFailure>()),
      );
      expect(server.revoked, {store.session!.deviceId});

      now = now.add(const Duration(days: 1));
      await auth.revalidate();
      expect(container.read(authControllerProvider).value, isNull);
      expect(store.session, isNull);
    });

    test('more answers lost than the server repeats: signed out', () async {
      final network = LossyAuthApi(repeatLimit: 1, clock: () => now);
      server = network;
      await signIn();
      network.losing = LostAnswer.timedOut;
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);
      for (var day = 0; day < 2; day++) {
        now = now.add(const Duration(days: 1));
        await auth.revalidate();
        expect(container.read(authControllerProvider).value, isNotNull);
      }

      network.losing = null;
      now = now.add(const Duration(days: 1));
      await auth.revalidate();

      expect(container.read(authControllerProvider).value, isNull);
    });
  });
}
