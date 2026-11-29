import '../domain/auth_models.dart';

/// The server's auth and account endpoints (`/v1/auth`, `/v1/account`).
///
/// Every method throws [AuthFailure] on failure.
abstract interface class AuthApi {
  /// `POST /v1/auth/email/start`: emails a one-time code to [email].
  Future<EmailChallenge> startEmailSignIn(String email);

  /// `POST /v1/auth/email/verify`: signs in, or signs up on first use.
  Future<TokenPair> verifyEmailSignIn({
    required String challengeId,
    required String code,
    required String deviceName,
  });

  /// `POST /v1/auth/google`: signs in with a Google ID token (Play build).
  Future<TokenPair> signInWithGoogle({
    required String idToken,
    required String deviceName,
  });

  /// `POST /v1/auth/refresh`: rotates [refreshToken] to [nextRefreshToken],
  /// a token made on this phone (`newRefreshToken`), or to one the server
  /// makes when it is null or the server does not take it; the answer says
  /// which. The old one stops working, and using it again signs the device
  /// out, except that the same two tokens sent again get the same answer
  /// while the next one is unused, a few times within a week: that is how a
  /// renewal whose answer was lost is asked again.
  Future<TokenPair> refresh(String refreshToken, {String? nextRefreshToken});

  /// `POST /v1/auth/sign-out`: signs this device out.
  Future<void> signOut(String accessToken);

  /// `GET /v1/auth/devices`: phones signed in to the account.
  Future<List<SignedInDevice>> listDevices(String accessToken);

  /// `DELETE /v1/auth/devices/{id}`: signs another phone out.
  Future<void> revokeDevice(String accessToken, String deviceId);

  /// `GET /v1/account`.
  Future<AccountInfo> getAccount(String accessToken);

  /// `DELETE /v1/account`: erases the account, its devices, sign-in history
  /// and every vault backup.
  Future<void> deleteAccount(String accessToken);

  /// Has the server email [policy] (the bundled Markdown) to [email], as
  /// text and a PDF. The address is used for this send only.
  Future<void> emailPolicyCopy(
    String accessToken, {
    required String email,
    required String policy,
  });
}

/// Stands in for the server when the build has no server URL.
class UnconfiguredAuthApi implements AuthApi {
  const UnconfiguredAuthApi();

  Never _fail() => throw const AuthFailure(AuthFailureKind.notConfigured);

  @override
  Future<EmailChallenge> startEmailSignIn(String email) async => _fail();

  @override
  Future<TokenPair> verifyEmailSignIn({
    required String challengeId,
    required String code,
    required String deviceName,
  }) async => _fail();

  @override
  Future<TokenPair> signInWithGoogle({
    required String idToken,
    required String deviceName,
  }) async => _fail();

  @override
  Future<TokenPair> refresh(
    String refreshToken, {
    String? nextRefreshToken,
  }) async => _fail();

  @override
  Future<void> signOut(String accessToken) async => _fail();

  @override
  Future<List<SignedInDevice>> listDevices(String accessToken) async => _fail();

  @override
  Future<void> revokeDevice(String accessToken, String deviceId) async =>
      _fail();

  @override
  Future<AccountInfo> getAccount(String accessToken) async => _fail();

  @override
  Future<void> deleteAccount(String accessToken) async => _fail();

  @override
  Future<void> emailPolicyCopy(
    String accessToken, {
    required String email,
    required String policy,
  }) async => _fail();
}
