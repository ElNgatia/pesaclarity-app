import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../config/flavor.dart';
import '../../../config/server_config.dart';
import '../../../core/network/pinned_http_client.dart';
import '../../../core/time/clock.dart';
import '../data/auth_api.dart';
import '../data/device_name.dart';
import '../data/google_id_token_source.dart';
import '../data/http_auth_api.dart';
import '../data/json_transport.dart';
import '../data/session_store.dart';
import '../domain/auth_models.dart';
import '../domain/email_address.dart';

/// The server's auth API, or a stand-in when the build has no server URL.
final authApiProvider = Provider<AuthApi>((ref) {
  final baseUrl = ref.watch(serverBaseUrlProvider);
  if (baseUrl == null) return const UnconfiguredAuthApi();
  return HttpAuthApi(
    baseUrl: baseUrl,
    transport: IoJsonTransport(
      client: ref.watch(httpClientFactoryProvider).create(),
    ),
  );
});

/// Where the refresh token is kept between launches.
final sessionStoreProvider = Provider<SessionStore>(
  (ref) => SecureSessionStore(),
);

final deviceNameSourceProvider = Provider<DeviceNameSource>(
  (ref) => const PlatformDeviceNameSource(),
);

/// How long [AuthController] waits before a renewal.
@immutable
class RenewalTiming {
  const RenewalTiming({this.nextTokenSettles = const Duration(seconds: 2)});

  /// How long a next refresh token named in this run is kept before a
  /// renewal sends it. A write to secure storage returns before Android has
  /// put it on disk (`SharedPreferences.apply()`), and a renewal killed
  /// in that moment, with the server done and the answer lost, would leave
  /// the phone with no record of the token the server now expects.
  final Duration nextTokenSettles;
}

final renewalTimingProvider = Provider<RenewalTiming>(
  (ref) => const RenewalTiming(),
);

/// Google sign-in: play builds with a server client id only. Foss builds
/// sign in by email.
final googleIdTokenSourceProvider = Provider<GoogleIdTokenSource>(
  (ref) => ref.watch(appFlavorProvider).allowsGoogleServices
      ? const PlatformGoogleIdTokenSource(serverClientId: googleServerClientId)
      : const UnavailableGoogleIdTokenSource(),
);

/// The signed-in account, as shown in Profile.
@immutable
class AccountSession {
  const AccountSession({
    required this.accountId,
    required this.deviceId,
    this.method,
    this.contact,
    this.displayName,
  });

  factory AccountSession.fromStored(StoredSession stored) => AccountSession(
    accountId: stored.accountId,
    deviceId: stored.deviceId,
    method: stored.method,
    contact: stored.contact,
    displayName: stored.displayName,
  );

  final String accountId;
  final String deviceId;
  final SignInMethod? method;

  /// The email address used to sign in, if any.
  final String? contact;

  final String? displayName;
}

/// Sign-in state: the signed-in account, or null when using the app without
/// one. Holds the short-lived access token in memory only.
class AuthController extends AsyncNotifier<AccountSession?> {
  String? _accessToken;
  DateTime? _accessExpiresAt;
  Future<String>? _refreshing;

  /// When a renewal last failed to get an answer, as kept with the session
  /// ([StoredSession.renewalFailedAt]), so the wait after it
  /// ([retryAfterFailure]) holds across starts too.
  DateTime? _failedAt;

  /// When a next refresh token was last named and written in this run;
  /// null when the saved one was read from an earlier run.
  DateTime? _namedAt;

  /// Refresh this long before the server's expiry, to allow for clock skew.
  static const _expiryMargin = Duration(seconds: 30);

  AuthApi get _api => ref.read(authApiProvider);
  SessionStore get _store => ref.read(sessionStoreProvider);
  RenewalTiming get _timing => ref.read(renewalTimingProvider);
  DateTime _now() => ref.read(clockProvider)();

  /// Whether the saved session could not be read when the app started, so
  /// "signed out" is only a guess until a later read succeeds.
  bool _unread = false;

  @override
  Future<AccountSession?> build() async {
    final StoredSession? stored;
    try {
      stored = await _store.read();
      _unread = false;
    } on Object {
      // Storage that throws shows as signed out, never a broken app. The
      // session is still saved: [revalidate] reads it again. This needs a
      // storage that throws rather than deletes what it cannot read: on
      // Android, `resetOnError: false`.
      _unread = true;
      return null;
    }
    if (stored == null) return null;
    _failedAt = stored.renewalFailedAt;
    return AccountSession.fromStored(await _withNextToken(stored));
  }

  /// Reads the saved session again after a start where reading it threw
  /// (the iOS Keychain while the phone is locked; Android's Keystore, now
  /// and then, with `resetOnError: false`), so a passing failure does not
  /// leave the person looking signed out until the app restarts.
  Future<void> _readAgain() async {
    final stored = await _store.read();
    _unread = false;
    if (stored != null && _session == null) {
      _failedAt = stored.renewalFailedAt;
      state = AsyncData(
        AccountSession.fromStored(await _withNextToken(stored)),
      );
    }
  }

  /// Names the next refresh token of a session saved by a version before
  /// there was one, as soon as the session is read, so that it is saved
  /// well before a renewal sends it ([RenewalTiming.nextTokenSettles]).
  Future<StoredSession> _withNextToken(StoredSession stored) async {
    if (isNextRefreshToken(stored.nextRefreshToken)) return stored;
    final named = stored.copyWith(nextRefreshToken: newRefreshToken());
    try {
      await _store.write(named);
    } on Object {
      // The renewal names one instead.
      return stored;
    }
    _namedAt = _now();
    return named;
  }

  AccountSession? get _session => state.value;

  /// Emails a sign-in code to [input], an email address as typed.
  Future<EmailChallenge> startEmailSignIn(String input) {
    final email = normaliseEmail(input);
    if (email == null) {
      throw const AuthFailure(AuthFailureKind.invalidEmail);
    }
    return _api.startEmailSignIn(email);
  }

  /// Checks [code] against [challenge] and signs in.
  Future<void> verifyEmailCode(EmailChallenge challenge, String code) async {
    final digits = code.replaceAll(RegExp(r'\s'), '');
    if (!RegExp(r'^\d{6,8}$').hasMatch(digits)) {
      throw const AuthFailure(AuthFailureKind.invalidCode);
    }
    final tokens = await _api.verifyEmailSignIn(
      challengeId: challenge.challengeId,
      code: digits,
      deviceName: await ref.read(deviceNameSourceProvider).deviceName(),
    );
    await _establish(tokens, SignInMethod.email, contact: challenge.email);
  }

  /// Signs in with Google. Returns false when the person cancels.
  Future<bool> signInWithGoogle() async {
    final google = ref.read(googleIdTokenSourceProvider);
    if (!google.isAvailable) {
      throw const AuthFailure(AuthFailureKind.unavailable);
    }
    final idToken = await google.requestIdToken();
    if (idToken == null) return false;
    final tokens = await _api.signInWithGoogle(
      idToken: idToken,
      deviceName: await ref.read(deviceNameSourceProvider).deviceName(),
    );
    await _establish(tokens, SignInMethod.google);
    return true;
  }

  /// Signs this phone out. Local tokens are always removed; returns whether
  /// the server also confirmed it.
  Future<bool> signOut() async {
    if (_session == null) return true;
    var confirmed = false;
    try {
      await _authorised((api, token) => api.signOut(token));
      confirmed = true;
    } on AuthFailure catch (failure) {
      confirmed = failure.kind == AuthFailureKind.sessionEnded;
    }
    await _endLocally();
    return confirmed;
  }

  /// Deletes the account on the server, then signs out here.
  Future<void> deleteAccount() async {
    await _authorised((api, token) => api.deleteAccount(token));
    await _endLocally();
  }

  /// Has the server email a copy of [policy] (bundled Markdown) to [email].
  Future<void> emailPolicyCopy({
    required String email,
    required String policy,
  }) => _authorised(
    (api, token) => api.emailPolicyCopy(token, email: email, policy: policy),
  );

  /// Phones signed in to this account, this one included.
  Future<List<SignedInDevice>> devices() =>
      _authorised((api, token) => api.listDevices(token));

  /// Signs another phone out of this account.
  Future<void> signOutDevice(String deviceId) =>
      _authorised((api, token) => api.revokeDevice(token, deviceId));

  Future<void> _establish(
    TokenPair tokens,
    SignInMethod method, {
    String? contact,
  }) async {
    final stored = StoredSession(
      refreshToken: tokens.refreshToken,
      nextRefreshToken: newRefreshToken(),
      accountId: tokens.accountId,
      deviceId: tokens.deviceId,
      method: method,
      contact: contact,
      displayName: tokens.displayName,
      refreshedAt: _now(),
    );
    await _store.write(stored);
    _namedAt = _now();
    _unread = false;
    _failedAt = null;
    _keepAccessToken(tokens);
    state = AsyncData(AccountSession.fromStored(stored));
    if (tokens.displayName == null) unawaited(_loadDisplayName());
  }

  Future<void> _loadDisplayName() async {
    try {
      final account = await _authorised((api, token) => api.getAccount(token));
      final name = account.displayName;
      final stored = await _store.read();
      if (name == null || stored == null) return;
      final updated = stored.copyWith(displayName: name);
      await _store.write(updated);
      state = AsyncData(AccountSession.fromStored(updated));
    } on Object {
      // Optional; the greeting falls back to a plain "Hi".
    }
  }

  void _keepAccessToken(TokenPair tokens) {
    _accessToken = tokens.accessToken;
    _accessExpiresAt = _now().add(tokens.expiresIn - _expiryMargin);
  }

  Future<void> _endLocally() async {
    _accessToken = null;
    _accessExpiresAt = null;
    _unread = false;
    _failedAt = null;
    try {
      await _store.clear();
    } on Object {
      // Nothing more to do; the token is unusable once the server revokes it.
    }
    state = const AsyncData(null);
  }

  /// A valid access token for the other services on our server, such as the
  /// vault, refreshed when due; null when nobody is signed in.
  ///
  /// [asked] says the person started what needs it (Back up now, a
  /// restore, deleting online copies): a renewal it needs is tried at
  /// once, as for everything else the person does. Without it, for what
  /// the app does by itself, it fails as offline without asking for
  /// [retryAfterFailure] after a renewal that got no answer.
  Future<String?> accessToken({bool asked = false}) async {
    await future;
    if (_session == null && _unread) {
      try {
        await _readAgain();
      } on Object {
        return null;
      }
    }
    if (_session == null) return null;
    return _validAccessToken(holdingBack: !asked);
  }

  /// How often [revalidate] asks the server at most.
  static const revalidateEvery = Duration(hours: 4);

  /// How long the app waits on its own after a renewal that got no answer
  /// before it tries again ([revalidate], [accessToken]). An answer lost
  /// after the server rotated the token makes the next try a repeat, which
  /// the server gives only a few times, so tries must not follow every
  /// return to the app, nor every start: the time of the failure is kept
  /// with the session. A run killed in the middle of a renewal (for an
  /// update) records nothing, so the next start tries at once.
  static const retryAfterFailure = Duration(minutes: 15);

  bool get _holdingBack {
    final failed = _failedAt;
    if (failed == null) return false;
    final now = _now();
    return !failed.isAfter(now) && now.difference(failed) < retryAfterFailure;
  }

  /// Renews the session with the server in the background, at most every
  /// [revalidateEvery], so that a phone back online stays signed in.
  ///
  /// Never throws and never waits on anything the app needs. Offline, or
  /// any other failure to get an answer, changes nothing: the next start
  /// or return to the front once [retryAfterFailure] has passed tries
  /// again. Only the server saying the session has ended (revoked, or
  /// signed out elsewhere) signs this phone out.
  Future<void> revalidate() async {
    try {
      await future;
      if (_session == null && _unread) await _readAgain();
      if (_session == null || _holdingBack) return;
      final last = (await _store.read())?.refreshedAt;
      final now = _now();
      if (last != null &&
          !last.isAfter(now) &&
          now.difference(last) < revalidateEvery) {
        return;
      }
      await (_refreshing ??= _refresh().whenComplete(() => _refreshing = null));
    } on Object {
      // Offline or a passing problem: nothing to do until the next try. An
      // ended session was already signed out by the refresh.
    }
  }

  /// Runs [call] with a valid access token, refreshing once on a 401.
  Future<T> _authorised<T>(
    Future<T> Function(AuthApi api, String token) call,
  ) async {
    if (_session == null) {
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    final api = _api;
    // A failed refresh has already ended the session, so it propagates as is.
    final token = await _validAccessToken();
    try {
      return await call(api, token);
    } on AuthFailure catch (failure) {
      if (failure.kind != AuthFailureKind.sessionEnded) rethrow;
    }
    // The access token was rejected early, for example after a server
    // restart; a refresh tells a revoked device apart from that.
    _accessToken = null;
    try {
      return await call(api, await _validAccessToken());
    } on AuthFailure catch (failure) {
      if (failure.kind == AuthFailureKind.sessionEnded) await _endLocally();
      rethrow;
    }
  }

  /// The access token in memory while it lasts, else a renewal's. With
  /// [holdingBack], for what the app does by itself, a renewal is not
  /// started for [retryAfterFailure] after one that failed.
  Future<String> _validAccessToken({bool holdingBack = false}) {
    final token = _accessToken;
    final expiresAt = _accessExpiresAt;
    if (token != null && expiresAt != null && _now().isBefore(expiresAt)) {
      return Future.value(token);
    }
    if (holdingBack && _refreshing == null && _holdingBack) {
      return Future.error(const AuthFailure(AuthFailureKind.network));
    }
    // One refresh at a time: reusing a rotated token signs the device out.
    return _refreshing ??= _refresh().whenComplete(() => _refreshing = null);
  }

  /// Notes that the renewal of [sent] got no answer, here and with the
  /// session, so the wait after it holds at the next start too.
  Future<void> _recordFailure(StoredSession sent) async {
    final at = _now();
    _failedAt = at;
    try {
      final current = await _store.read();
      // Not on a session signed out of, or signed in to, since.
      if (current == null || current.refreshToken != sent.refreshToken) return;
      await _store.write(current.copyWith(renewalFailedAt: at));
    } on Object {
      // This run still waits; only a start within the wait tries sooner.
    }
  }

  /// Rotates the refresh token and returns a new access token.
  ///
  /// The token to rotate to is made here and saved before the server hears
  /// of it ([StoredSession.nextRefreshToken]): at the previous renewal, at
  /// sign-in, or when a session from an earlier version is first read, and
  /// in this run at least [RenewalTiming.nextTokenSettles] before it is
  /// sent. So when the answer is lost (the app is closed for an update,
  /// the phone loses signal, a server just starting answers after the app
  /// stopped waiting), the next try sends the same two tokens and the
  /// server answers it again. With a token only the server knew, that next
  /// try would look like a stolen token, and the server would sign this
  /// phone out.
  ///
  /// The server answers the same two tokens to anyone, a copy of this
  /// phone's storage too, until this phone's next renewal uses the token
  /// they rotated to: at most three times, each recorded. The app makes no
  /// extra renewal to use it sooner. One sent while a slow copy of this
  /// renewal is still on its way to the server (held by a server instance
  /// starting cold) turns that copy into a reuse, and the server would
  /// sign this phone out.
  Future<String> _refresh() async {
    var stored = await _store.read();
    if (stored == null) {
      await _endLocally();
      throw const AuthFailure(AuthFailureKind.sessionEnded);
    }
    if (!isNextRefreshToken(stored.nextRefreshToken)) {
      // Naming it when the session was read failed: name it now.
      stored = stored.copyWith(nextRefreshToken: newRefreshToken());
      await _store.write(stored);
      _namedAt = _now();
    }
    final named = _namedAt;
    if (named != null) {
      // A clock set back since then waits the whole time, never longer.
      final kept = _now().difference(named);
      final settles = _timing.nextTokenSettles;
      if (kept < settles) {
        await Future<void>.delayed(kept.isNegative ? settles : settles - kept);
      }
    }
    final TokenPair tokens;
    try {
      tokens = await _api.refresh(
        stored.refreshToken,
        nextRefreshToken: stored.nextRefreshToken,
      );
    } on AuthFailure catch (failure) {
      if (failure.kind == AuthFailureKind.sessionEnded) {
        await _endLocally();
      } else {
        await _recordFailure(stored);
      }
      rethrow;
    } on Object {
      await _recordFailure(stored);
      rethrow;
    }
    _failedAt = null;
    // The answer names the token now in force: the one sent, or the
    // server's own from a server that does not take ours. The token after
    // it is saved in the same write, ready before the next renewal starts.
    final updated = stored.renewed(
      refreshToken: tokens.refreshToken,
      nextRefreshToken: newRefreshToken(),
      displayName: tokens.displayName,
      at: _now(),
    );
    await _store.write(updated);
    _namedAt = _now();
    _keepAccessToken(tokens);
    if (tokens.displayName != null &&
        tokens.displayName != _session?.displayName) {
      state = AsyncData(AccountSession.fromStored(updated));
    }
    return tokens.accessToken;
  }
}

final authControllerProvider =
    AsyncNotifierProvider<AuthController, AccountSession?>(AuthController.new);

/// The signed-in person's name for the Home greeting ("Hi, John"), or null.
final displayNameProvider = Provider<String?>(
  (ref) => ref.watch(authControllerProvider).value?.displayName,
);
