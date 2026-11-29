// The refresh token a renewal rotates to is made on the phone and saved
// before the server hears of it, so a renewal whose answer is lost can be
// asked again with the same two tokens (session_survives_update_test.dart
// has what that does for the person). The server is the fake in
// fake_auth.dart, which follows the real one's rules.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/features/auth/application/auth_controller.dart';
import 'package:pesaclarity/src/features/auth/data/session_store.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';

import '../../helpers/fake_auth.dart';

/// A server that tells [onRefresh] the next token each refresh names.
class _WatchedServer extends FakeAuthApi {
  _WatchedServer(this.onRefresh);

  final void Function(String? nextRefreshToken) onRefresh;

  @override
  Future<TokenPair> refresh(String refreshToken, {String? nextRefreshToken}) {
    onRefresh(nextRefreshToken);
    return super.refresh(refreshToken, nextRefreshToken: nextRefreshToken);
  }
}

void main() {
  late FakeAuthApi server;
  late InMemorySessionStore store;
  late DateTime now;

  setUp(() {
    now = DateTime.utc(2026, 11, 28, 9);
    server = FakeAuthApi(clock: () => now);
    store = InMemorySessionStore();
  });

  ProviderContainer open({RenewalTiming? timing}) {
    final container = ProviderContainer(
      overrides: [
        authApiProvider.overrideWithValue(server),
        sessionStoreProvider.overrideWithValue(store),
        deviceNameSourceProvider.overrideWithValue(
          const FakeDeviceNameSource(),
        ),
        clockProvider.overrideWithValue(() => now),
        if (timing != null) renewalTimingProvider.overrideWithValue(timing),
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

  test('is 32 random bytes in the form the server takes', () {
    final tokens = {for (var i = 0; i < 50; i++) newRefreshToken()};

    expect(tokens, hasLength(50));
    for (final token in tokens) {
      expect(token, matches(RegExp(r'^[A-Za-z0-9_-]{43}$')));
      expect(base64Url.decode('$token='), hasLength(32));
      expect(isNextRefreshToken(token), isTrue);
    }
    expect(isNextRefreshToken(null), isFalse);
    expect(isNextRefreshToken('too-short'), isFalse);
    expect(isNextRefreshToken('has spaces ${'x' * 32}'), isFalse);
    // Exactly the server's shape: not longer, padded, or a last character
    // that 32 bytes cannot end in.
    final token = newRefreshToken();
    expect(isNextRefreshToken('${token}A'), isFalse);
    expect(isNextRefreshToken('$token='), isFalse);
    expect(isNextRefreshToken('x' * 43), isFalse);
    expect(isNextRefreshToken('${'x' * 42}A'), isTrue);
  });

  test('is saved at sign-in, with the session', () async {
    await signIn();

    expect(isNextRefreshToken(store.session!.nextRefreshToken), isTrue);
    expect(store.session!.nextRefreshToken, isNot(store.session!.refreshToken));
  });

  // The store is in memory: this is the order of the write and the
  // request. Whether the write has reached the disk by then is the next
  // test's.
  test('is written to the session store before the server hears of '
      'it', () async {
    // A session from before this version has none yet.
    store = InMemorySessionStore(
      const StoredSession(
        refreshToken: 'refresh-made-up-0001',
        accountId: 'account-test-1',
        deviceId: 'device-test-1',
      ),
    );
    final asked = <(String?, String?)>[];
    server = _WatchedServer((sent) {
      asked.add((sent, store.session!.nextRefreshToken));
    })..knowSession('refresh-made-up-0001', 'device-test-1');

    final container = open();
    await container.read(authControllerProvider.future);
    final auth = container.read(authControllerProvider.notifier);
    await auth.revalidate();
    now = now.add(const Duration(days: 1));
    await auth.revalidate();

    expect(asked, hasLength(2));
    for (final (sent, saved) in asked) {
      expect(isNextRefreshToken(sent), isTrue);
      expect(saved, sent, reason: 'sent a token that was not saved first');
    }
    expect(asked[0].$1, isNot(asked[1].$1), reason: 'one token per renewal');
  });

  test('of a session an older version saved is named and saved when the '
      'session is read, before any renewal', () async {
    store = InMemorySessionStore(
      const StoredSession(
        refreshToken: 'refresh-made-up-0001',
        accountId: 'account-test-1',
        deviceId: 'device-test-1',
      ),
    );

    final container = open();
    expect(await container.read(authControllerProvider.future), isNotNull);

    expect(isNextRefreshToken(store.session!.nextRefreshToken), isTrue);
    expect(store.session!.refreshToken, 'refresh-made-up-0001');
    expect(server.calls, isEmpty);
  });

  test('named in this run has reached the disk before a renewal sends it, '
      'so a renewal killed with its answer lost is asked again', () async {
    // Android's write returns before the disk has it.
    final slow = SlowDiskSessionStore(
      const Duration(milliseconds: 50),
      const StoredSession(
        refreshToken: 'refresh-made-up-0001',
        accountId: 'account-test-1',
        deviceId: 'device-test-1',
      ),
    );
    store = slow;
    final network = LossyAuthApi(clock: () => now)
      ..knowSession('refresh-made-up-0001', 'device-test-1')
      ..losing = LostAnswer.appClosed;
    server = network;

    // The first start of this version renews at once, and is killed for
    // something as soon as the server has rotated the token.
    final first = open();
    await first.read(authControllerProvider.future);
    final handled = network.handled.future;
    unawaited(first.read(authControllerProvider.notifier).revalidate());
    await handled;
    first.dispose();

    // The next start reads what was on disk.
    store = InMemorySessionStore(slow.disk);
    network.losing = null;
    final next = open();
    expect(await next.read(authControllerProvider.future), isNotNull);
    await next.read(authControllerProvider.notifier).revalidate();

    expect(next.read(authControllerProvider).value, isNotNull);
    expect(network.revoked, isEmpty, reason: 'taken for a stolen token');
    expect(network.events, ['refresh_repeated']);
  });

  // A server instance starting cold can hold a renewal for longer than the
  // app waits, and act on it after the phone has asked again and saved the
  // answer. That late copy must be answered again, not taken for a stolen
  // token, so nothing may use the token it rotates to before the phone's
  // next ordinary renewal. These run on the test binding's fake clock, so a
  // minute of the app's own timers passes without the test waiting for it.
  group('a renewal the server acts on late', () {
    late HeldAuthApi held;

    setUp(() => server = held = HeldAuthApi(clock: () => now));

    void expectStillSignedIn(ProviderContainer container) {
      expect(container.read(authControllerProvider).value, isNotNull);
      expect(held.revoked, isEmpty, reason: 'taken for a stolen token');
      expect(held.events, ['refresh_repeated']);
      expect(held.unusedRefreshTokens, {store.session!.refreshToken});
    }

    testWidgets('after the person asked again, within the wait after it: '
        'still signed in', (tester) async {
      await tester.runAsync(signIn);
      now = now.add(const Duration(days: 1));
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);

      held.holding = LostAnswer.timedOut;
      await auth.revalidate(); // the app stops waiting; the server has not
      await auth.devices(); // the person opens Devices, which asks at once
      await tester.pump(const Duration(minutes: 1));
      await held.deliver(); // the held renewal reaches the server at last
      now = now.add(const Duration(hours: 5));
      await auth.revalidate();

      expectStillSignedIn(container);
    });

    testWidgets('after the app was killed in the middle of it and started '
        'again: still signed in', (tester) async {
      await tester.runAsync(signIn);
      now = now.add(const Duration(days: 1));
      final before = open();
      await before.read(authControllerProvider.future);
      held.holding = LostAnswer.appClosed;
      unawaited(before.read(authControllerProvider.notifier).revalidate());
      await tester.pump();
      expect(held.calls.last, 'refresh (held)');
      before.dispose(); // killed for the update

      final after = open();
      await after.read(authControllerProvider.future);
      final auth = after.read(authControllerProvider.notifier);
      await auth.revalidate(); // nothing was recorded: it tries at once
      await tester.pump(const Duration(minutes: 1));
      await held.deliver();
      now = now.add(const Duration(hours: 5));
      await auth.revalidate();

      expectStillSignedIn(after);
    });

    testWidgets('after the answer to the app\'s own retry: still signed '
        'in', (tester) async {
      await tester.runAsync(signIn);
      now = now.add(const Duration(days: 1));
      final container = open();
      await container.read(authControllerProvider.future);
      final auth = container.read(authControllerProvider.notifier);

      held.holding = LostAnswer.timedOut;
      await auth.revalidate();
      now = now.add(AuthController.retryAfterFailure);
      await auth.revalidate(); // the retry is the rotation, and is answered
      expect(held.events, isEmpty);
      await tester.pump(const Duration(minutes: 1));
      await held.deliver(); // the first try lands: answered again
      now = now.add(const Duration(hours: 5));
      await auth.revalidate();

      expectStillSignedIn(container);
    });
  });

  test('asking again sends the same two tokens and makes no second token on '
      'the server', () async {
    final network = LossyAuthApi(clock: () => now);
    server = network;
    await signIn();
    now = now.add(const Duration(days: 1));
    network.losing = LostAnswer.timedOut;
    final container = open();
    await container.read(authControllerProvider.future);
    final auth = container.read(authControllerProvider.notifier);
    await auth.revalidate();
    final pending = store.session!;

    network.losing = null;
    now = now.add(AuthController.retryAfterFailure);
    await auth.revalidate();

    // The token the server rotated to is the one this phone named.
    expect(store.session!.refreshToken, pending.nextRefreshToken);
    expect(server.unusedRefreshTokens, {pending.nextRefreshToken});
    expect(store.session!.nextRefreshToken, isNot(pending.nextRefreshToken));
  });

  test('a server that makes its own tokens is followed', () async {
    // The server as deployed before this change ignores the field.
    server.takesNextToken = false;
    await signIn();
    now = now.add(const Duration(days: 1));

    final container = open();
    await container.read(authControllerProvider.future);
    final auth = container.read(authControllerProvider.notifier);
    await auth.revalidate();

    expect(store.session!.refreshToken, startsWith('refresh-'));
    expect(server.unusedRefreshTokens, {store.session!.refreshToken});
    now = now.add(const Duration(days: 1));
    await auth.revalidate();
    expect(container.read(authControllerProvider).value, isNotNull);
    expect(server.revoked, isEmpty);
  });

  test('is kept with the session, which a version without it still reads', () {
    final session = StoredSession(
      refreshToken: 'refresh-made-up-0001',
      nextRefreshToken: newRefreshToken(),
      accountId: 'account-test-1',
      deviceId: 'device-test-1',
      method: SignInMethod.email,
      refreshedAt: now,
    );

    final json =
        jsonDecode(jsonEncode(session.toJson())) as Map<String, Object?>;
    final read = StoredSession.fromJson(json);

    expect(read.nextRefreshToken, session.nextRefreshToken);
    // The fields 0.5.13 reads are all still there, under the same names.
    for (final field in [
      'refreshToken',
      'accountId',
      'deviceId',
      'method',
      'contact',
      'displayName',
      'refreshedAt',
    ]) {
      expect(json.containsKey(field), isTrue, reason: field);
    }
  });

  test('a session saved by an older version is read with none', () async {
    FlutterSecureStorage.setMockInitialValues({
      'pesaclarity.auth.session.v1': jsonEncode({
        'refreshToken': 'refresh-made-up-0001',
        'accountId': 'account-test-1',
        'deviceId': 'device-test-1',
        'method': 'email',
        'contact': null,
        'displayName': null,
        'refreshedAt': '2026-11-27T06:00:00.000Z',
      }),
    });

    final session = (await SecureSessionStore().read())!;

    expect(session.nextRefreshToken, isNull);
  });
}
