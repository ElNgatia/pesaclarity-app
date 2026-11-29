import 'dart:async';

import 'package:pesaclarity/src/features/auth/data/auth_api.dart';
import 'package:pesaclarity/src/features/auth/data/device_name.dart';
import 'package:pesaclarity/src/features/auth/data/google_id_token_source.dart';
import 'package:pesaclarity/src/features/auth/data/session_store.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';

/// [SessionStore] in memory, standing in for Keystore-backed storage.
class InMemorySessionStore implements SessionStore {
  InMemorySessionStore([this.session]);

  StoredSession? session;
  int writes = 0;

  @override
  Future<StoredSession?> read() async => session;

  @override
  Future<void> write(StoredSession session) async {
    writes++;
    this.session = session;
  }

  @override
  Future<void> clear() async => session = null;
}

class FakeDeviceNameSource implements DeviceNameSource {
  const FakeDeviceNameSource([this.name = 'Tecno Spark 20']);

  final String name;

  @override
  Future<String> deviceName() async => name;
}

class FakeGoogleIdTokenSource implements GoogleIdTokenSource {
  FakeGoogleIdTokenSource({this.idToken = 'google-id-token'});

  /// What the picker returns; null means the person cancelled.
  String? idToken;

  @override
  bool get isAvailable => true;

  @override
  Future<String?> requestIdToken() async => idToken;
}

/// An in-memory server that follows the real one's rules: six-digit codes,
/// refresh token rotation with reuse detection, a refresh asked again
/// after a lost answer (`refresh_tokens` in the backend's
/// `src/ngome/auth/service.py`), and device revocation.
class FakeAuthApi implements AuthApi {
  FakeAuthApi({
    this.code = '123456',
    this.displayName,
    this.accessTtl = const Duration(minutes: 10),
    this.takesNextToken = true,
    this.repeatLimit = 3,
    this.repeatWindow = const Duration(hours: 168),
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final String code;
  String? displayName;
  Duration accessTtl;

  /// The server's own time, which the phone's clock does not move.
  final DateTime Function() clock;

  /// False for a server from before the app could name its next refresh
  /// token: it makes every token itself and answers no refresh twice.
  bool takesNextToken;

  /// How many times a refresh is answered again (the server's
  /// `NGOME_REFRESH_REPEAT_LIMIT`).
  int repeatLimit;

  /// For how long after a token was rotated that is asked again (the
  /// server's `NGOME_REFRESH_REPEAT_WINDOW_HOURS`).
  Duration repeatWindow;

  /// How long a refresh token works unused (`NGOME_REFRESH_TOKEN_TTL_DAYS`).
  static const refreshTtl = Duration(days: 30);

  /// The auth events the server records about refreshes, by their names
  /// there: `refresh_repeated` and `refresh_reuse`.
  final events = <String>[];

  /// Set to make every call fail as if offline.
  bool offline = false;

  final calls = <String>[];
  final devices = <String, SignedInDevice>{};
  final revoked = <String>{};
  bool accountDeleted = false;

  final _refreshTokens = <String, String>{}; // token -> device id
  final _issuedAt = <String, DateTime>{}; // refresh token -> when made
  final _usedAt = <String, DateTime>{}; // refresh token -> when rotated
  final _successors = <String, String>{}; // used token -> the one after it
  final _repeats = <String, int>{}; // used token -> times answered again
  final _accessTokens = <String, String>{}; // token -> device id
  var _serial = 0;

  /// Refresh tokens that still work, one per signed-in device.
  Set<String> get unusedRefreshTokens => {
    for (final token in _refreshTokens.keys)
      if (!_usedAt.containsKey(token) &&
          !revoked.contains(_refreshTokens[token]))
        token,
  };

  bool _expired(String refreshToken, DateTime now) =>
      !_issuedAt[refreshToken]!.add(refreshTtl).isAfter(now);

  void _check(String name) {
    calls.add(name);
    if (offline) throw const AuthFailure(AuthFailureKind.network);
  }

  String _deviceFor(String accessToken) {
    final device = _accessTokens[accessToken];
    if (device == null || revoked.contains(device) || accountDeleted) {
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    return device;
  }

  TokenPair _issue(String deviceId, {String? refreshToken}) {
    final refresh = refreshToken ?? 'refresh-${_serial + 1}';
    _refreshTokens[refresh] = deviceId;
    _issuedAt[refresh] = clock();
    return _answer(deviceId, refresh);
  }

  /// A new access token, with [refresh] as the refresh token in force.
  TokenPair _answer(String deviceId, String refresh) {
    _serial++;
    final access = 'access-$_serial';
    _accessTokens[access] = deviceId;
    return TokenPair(
      accessToken: access,
      refreshToken: refresh,
      expiresIn: accessTtl,
      accountId: 'account-1',
      deviceId: deviceId,
      displayName: displayName,
    );
  }

  TokenPair _signIn(String deviceName) {
    final id = 'device-${devices.length + 1}';
    final now = DateTime.utc(2026, 10, 2);
    devices[id] = SignedInDevice(
      id: id,
      name: deviceName,
      createdAt: now,
      lastSeenAt: now,
      current: false,
    );
    return _issue(id);
  }

  /// Adds another phone to the account, as if signed in elsewhere.
  /// Knows [refreshToken] as [deviceId]'s, as for a phone that signed in
  /// before the test began.
  void knowSession(String refreshToken, String deviceId) {
    _refreshTokens[refreshToken] = deviceId;
    _issuedAt[refreshToken] = clock();
  }

  void addOtherDevice(String id, String name, DateTime lastSeenAt) {
    devices[id] = SignedInDevice(
      id: id,
      name: name,
      createdAt: lastSeenAt,
      lastSeenAt: lastSeenAt,
      current: false,
    );
  }

  /// Expires every access token, as after a server restart.
  void expireAccessTokens() => _accessTokens.clear();

  @override
  Future<EmailChallenge> startEmailSignIn(String email) async {
    _check('email/start');
    return EmailChallenge(
      challengeId: 'challenge-1',
      email: email,
      expiresIn: const Duration(minutes: 5),
    );
  }

  @override
  Future<TokenPair> verifyEmailSignIn({
    required String challengeId,
    required String code,
    required String deviceName,
  }) async {
    _check('email/verify');
    if (code != this.code) throw const AuthFailure(AuthFailureKind.invalidCode);
    return _signIn(deviceName);
  }

  @override
  Future<TokenPair> signInWithGoogle({
    required String idToken,
    required String deviceName,
  }) async {
    _check('google');
    return _signIn(deviceName);
  }

  @override
  Future<TokenPair> refresh(
    String refreshToken, {
    String? nextRefreshToken,
  }) async {
    _check('refresh');
    final now = clock();
    final next = takesNextToken ? nextRefreshToken : null;
    final device = _refreshTokens[refreshToken];
    if (device == null || revoked.contains(device) || accountDeleted) {
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    final usedAt = _usedAt[refreshToken];
    if (usedAt != null) {
      // Asked again: the same answer, only for the token it was rotated
      // to on the same device, while that one is unused and unexpired,
      // within the window after the rotation and only a few times.
      final repeats = _repeats[refreshToken] ?? 0;
      if (next != null &&
          _successors[refreshToken] == next &&
          _refreshTokens[next] == device &&
          !_usedAt.containsKey(next) &&
          !_expired(next, now) &&
          now.difference(usedAt) < repeatWindow &&
          repeats < repeatLimit) {
        _repeats[refreshToken] = repeats + 1;
        events.add('refresh_repeated');
        return _answer(device, next);
      }
      revoked.add(device);
      events.add('refresh_reuse');
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    if (_expired(refreshToken, now)) {
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    _usedAt[refreshToken] = now;
    // A next token that is already a token is not taken.
    final tokens = _issue(
      device,
      refreshToken: _refreshTokens.containsKey(next) ? null : next,
    );
    _successors[refreshToken] = tokens.refreshToken;
    return tokens;
  }

  @override
  Future<void> signOut(String accessToken) async {
    _check('sign-out');
    revoked.add(_deviceFor(accessToken));
  }

  @override
  Future<List<SignedInDevice>> listDevices(String accessToken) async {
    _check('devices');
    final me = _deviceFor(accessToken);
    return [
      for (final device in devices.values)
        if (!revoked.contains(device.id))
          SignedInDevice(
            id: device.id,
            name: device.name,
            createdAt: device.createdAt,
            lastSeenAt: device.lastSeenAt,
            current: device.id == me,
          ),
    ];
  }

  @override
  Future<void> revokeDevice(String accessToken, String deviceId) async {
    _check('revoke');
    _deviceFor(accessToken);
    if (!devices.containsKey(deviceId) || !revoked.add(deviceId)) {
      throw const AuthFailure(AuthFailureKind.notFound);
    }
  }

  @override
  Future<AccountInfo> getAccount(String accessToken) async {
    _check('account');
    _deviceFor(accessToken);
    return AccountInfo(
      id: 'account-1',
      method: SignInMethod.email,
      createdAt: DateTime.utc(2026, 10, 2),
      displayName: displayName,
    );
  }

  @override
  Future<void> deleteAccount(String accessToken) async {
    _check('delete');
    _deviceFor(accessToken);
    accountDeleted = true;
  }

  /// Policy copies the server was asked to email, as (address, policy).
  final policyCopies = <(String, String)>[];

  @override
  Future<void> emailPolicyCopy(
    String accessToken, {
    required String email,
    required String policy,
  }) async {
    _check('policyCopy');
    _deviceFor(accessToken);
    if (!email.contains('@')) {
      throw const AuthFailure(AuthFailureKind.invalidEmail);
    }
    policyCopies.add((email, policy));
  }
}

/// How the answer to a refresh is lost after the server has done the work.
enum LostAnswer {
  /// The app is gone first (closed for an update, swiped away): nothing
  /// after the request runs.
  appClosed,

  /// The app stops waiting, or the connection drops on the way back.
  timedOut,
}

/// A [FakeAuthApi] whose answers to refreshes are lost while [losing] is
/// set: the server rotates the token, and the phone never hears of it.
class LossyAuthApi extends FakeAuthApi {
  LossyAuthApi({super.repeatLimit, super.clock});

  LostAnswer? losing;

  /// Completes each time the server has handled a refresh.
  var handled = Completer<void>();

  @override
  Future<TokenPair> refresh(
    String refreshToken, {
    String? nextRefreshToken,
  }) async {
    final lost = losing;
    final TokenPair tokens;
    try {
      tokens = await super.refresh(
        refreshToken,
        nextRefreshToken: nextRefreshToken,
      );
    } finally {
      handled.complete();
      handled = Completer<void>();
    }
    return switch (lost) {
      null => tokens,
      LostAnswer.appClosed => Completer<TokenPair>().future,
      LostAnswer.timedOut => throw const AuthFailure(AuthFailureKind.network),
    };
  }
}

/// A [FakeAuthApi] where the next refresh is held up on its way while
/// [holding] is set, as by a server instance starting cold: the phone hears
/// nothing back, as [holding] says, and the server acts on the refresh
/// only when [deliver] runs.
class HeldAuthApi extends FakeAuthApi {
  HeldAuthApi({super.clock});

  /// How the phone loses the answer to the next refresh, which is held.
  LostAnswer? holding;

  final _held = <(String, String?)>[];

  /// The held refreshes reach the server now. Nobody waits for the answers.
  Future<void> deliver() async {
    final held = List.of(_held);
    _held.clear();
    for (final (refreshToken, nextRefreshToken) in held) {
      try {
        await super.refresh(refreshToken, nextRefreshToken: nextRefreshToken);
      } on AuthFailure {
        // The server's verdict is in [events] and [revoked].
      }
    }
  }

  @override
  Future<TokenPair> refresh(
    String refreshToken, {
    String? nextRefreshToken,
  }) async {
    final lost = holding;
    if (lost == null) {
      return super.refresh(refreshToken, nextRefreshToken: nextRefreshToken);
    }
    holding = null;
    calls.add('refresh (held)');
    _held.add((refreshToken, nextRefreshToken));
    return switch (lost) {
      LostAnswer.appClosed => Completer<TokenPair>().future,
      LostAnswer.timedOut => throw const AuthFailure(AuthFailureKind.network),
    };
  }
}

/// A [SessionStore] whose writes stop reaching the disk while
/// [losingWrites] is set, as when the app is killed before the system has
/// flushed them.
class ForgetfulSessionStore extends InMemorySessionStore {
  bool losingWrites = false;

  @override
  Future<void> write(StoredSession session) async {
    if (!losingWrites) await super.write(session);
  }
}

/// A [SessionStore] whose writes reach the disk [flushAfter] after they
/// return, as with Android's `SharedPreferences.apply()`: this run reads
/// them at once, a run after the app is killed reads only [disk].
class SlowDiskSessionStore extends InMemorySessionStore {
  SlowDiskSessionStore(this.flushAfter, [super.session]) : disk = session;

  final Duration flushAfter;

  /// What is on disk: what the next run reads if the app is killed now.
  StoredSession? disk;

  @override
  Future<void> write(StoredSession session) async {
    await super.write(session);
    Timer(flushAfter, () => disk = session);
  }

  @override
  Future<void> clear() async {
    await super.clear();
    Timer(flushAfter, () => disk = null);
  }
}
