// The fake server (test/helpers/fake_auth.dart) answers a refresh asked
// again by the real one's rules (`refresh_tokens` in the backend's
// src/ngome/auth/service.py, tested in its tests/test_auth.py), so the
// app's tests cannot pass on a rule the server does not have.
import 'package:flutter_test/flutter_test.dart';
import 'package:pesaclarity/src/features/auth/data/session_store.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';

import '../../helpers/fake_auth.dart';

void main() {
  late DateTime now;
  late FakeAuthApi server;
  late String first;
  late String next;

  setUp(() async {
    now = DateTime.utc(2026, 11, 28, 9);
    server = FakeAuthApi(clock: () => now)
      ..knowSession('refresh-made-up-0001', 'device-1');
    first = 'refresh-made-up-0001';
    next = newRefreshToken();
    await server.refresh(first, nextRefreshToken: next);
  });

  Future<bool> askAgain() async {
    try {
      final tokens = await server.refresh(first, nextRefreshToken: next);
      expect(tokens.refreshToken, next);
      return true;
    } on AuthFailure catch (failure) {
      expect(failure.kind, AuthFailureKind.sessionEnded);
      return false;
    }
  }

  test('asked again: answered three times, recorded, then reuse', () async {
    expect(server.repeatLimit, 3);
    for (var i = 0; i < 3; i++) {
      expect(await askAgain(), isTrue);
    }
    expect(server.events, List.filled(3, 'refresh_repeated'));

    expect(await askAgain(), isFalse);
    expect(server.events.last, 'refresh_reuse');
    expect(server.revoked, {'device-1'});
  });

  for (final (hours, answered) in [(167, true), (168, false)]) {
    test('asked again $hours hours after the rotation: '
        '${answered ? 'answered' : 'reuse'}', () async {
      now = now.add(Duration(hours: hours));

      expect(await askAgain(), answered);
      expect(server.revoked.isEmpty, answered);
    });
  }

  test('asked again once the next token has been used: reuse', () async {
    await server.refresh(next, nextRefreshToken: newRefreshToken());

    expect(await askAgain(), isFalse);
    expect(server.events, ['refresh_reuse']);
  });

  test('asked again with any other next token: reuse', () async {
    next = newRefreshToken();

    expect(await askAgain(), isFalse);
    expect(server.revoked, {'device-1'});
  });

  test('a refresh token unused for 30 days has expired, and the device is '
      'not revoked for it', () async {
    final unused = server.unusedRefreshTokens.single;
    now = now.add(FakeAuthApi.refreshTtl);

    await expectLater(
      server.refresh(unused, nextRefreshToken: newRefreshToken()),
      throwsA(isA<AuthFailure>()),
    );
    expect(server.revoked, isEmpty);
    expect(server.events, isEmpty);
  });

  test('asked again after the next token expired: reuse', () async {
    // A window as long as a token lasts, so that the expiry decides.
    server.repeatWindow = const Duration(days: 31);
    now = now.add(FakeAuthApi.refreshTtl);

    expect(await askAgain(), isFalse);
    expect(server.events, ['refresh_reuse']);
  });
}
