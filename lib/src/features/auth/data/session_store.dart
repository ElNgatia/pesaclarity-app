import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../data/secure_storage.dart';
import '../domain/auth_models.dart';

/// A new refresh token for the server to rotate to: 32 random bytes from
/// the system's secure generator, as the server makes its own, in the 43
/// URL-safe characters the server accepts. The server can check only the
/// shape and keeps a plain digest of it, so that the bytes are random is up
/// to this function.
String newRefreshToken([Random? random]) {
  final source = random ?? Random.secure();
  final bytes = List<int>.generate(32, (_) => source.nextInt(256));
  return base64Url.encode(bytes).replaceAll('=', '');
}

/// Whether [token] has the shape the server takes as a next refresh token,
/// exactly what [newRefreshToken] makes: 32 bytes as unpadded URL-safe
/// base64, whose 43rd character carries only 4 bits.
bool isNextRefreshToken(String? token) =>
    token != null &&
    RegExp(r'^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$').hasMatch(token);

/// What the phone keeps between launches for a signed-in account.
///
/// The access token is deliberately absent: it lives in memory only.
@immutable
class StoredSession {
  const StoredSession({
    required this.refreshToken,
    required this.accountId,
    required this.deviceId,
    this.nextRefreshToken,
    this.method,
    this.contact,
    this.displayName,
    this.refreshedAt,
    this.renewalFailedAt,
  });

  factory StoredSession.fromJson(Map<String, Object?> json) => StoredSession(
    refreshToken: json['refreshToken']! as String,
    accountId: json['accountId']! as String,
    deviceId: json['deviceId']! as String,
    nextRefreshToken: json['nextRefreshToken'] as String?,
    method: SignInMethod.fromName(json['method'] as String?),
    contact: json['contact'] as String?,
    displayName: json['displayName'] as String?,
    refreshedAt: DateTime.tryParse(json['refreshedAt'] as String? ?? ''),
    renewalFailedAt: DateTime.tryParse(
      json['renewalFailedAt'] as String? ?? '',
    ),
  );

  final String refreshToken;

  /// The refresh token the next renewal asks the server to rotate to, made
  /// here and saved before the server hears of it. A renewal whose answer
  /// never arrives (the app closed for an update, no signal, a slow
  /// server) is then asked again with the same two tokens, and the server
  /// gives the same answer instead of taking the second try for a stolen
  /// token and signing the phone out. Null in a session saved by a version
  /// before this, until this version first reads it.
  final String? nextRefreshToken;

  final String accountId;
  final String deviceId;
  final SignInMethod? method;

  /// The email address used to sign in, shown in Profile.
  final String? contact;

  final String? displayName;

  /// When the server last renewed the session.
  final DateTime? refreshedAt;

  /// When a renewal since the last one that worked got no answer, by this
  /// phone's clock; null once one works. Not secret: it is kept so that
  /// the app's wait after a failed renewal holds across starts too.
  final DateTime? renewalFailedAt;

  StoredSession copyWith({
    String? nextRefreshToken,
    String? displayName,
    DateTime? renewalFailedAt,
  }) => StoredSession(
    refreshToken: refreshToken,
    nextRefreshToken: nextRefreshToken ?? this.nextRefreshToken,
    accountId: accountId,
    deviceId: deviceId,
    method: method,
    contact: contact,
    displayName: displayName ?? this.displayName,
    refreshedAt: refreshedAt,
    renewalFailedAt: renewalFailedAt ?? this.renewalFailedAt,
  );

  /// This session once a renewal at [at] has worked: [refreshToken] is the
  /// token in force, [nextRefreshToken] the one to rotate to next, and no
  /// failed renewal is left to wait after.
  StoredSession renewed({
    required String refreshToken,
    required String nextRefreshToken,
    required DateTime at,
    String? displayName,
  }) => StoredSession(
    refreshToken: refreshToken,
    nextRefreshToken: nextRefreshToken,
    accountId: accountId,
    deviceId: deviceId,
    method: method,
    contact: contact,
    displayName: displayName ?? this.displayName,
    refreshedAt: at,
  );

  Map<String, Object?> toJson() => {
    'refreshToken': refreshToken,
    'nextRefreshToken': nextRefreshToken,
    'accountId': accountId,
    'deviceId': deviceId,
    'method': method?.name,
    'contact': contact,
    'displayName': displayName,
    'refreshedAt': refreshedAt?.toUtc().toIso8601String(),
    'renewalFailedAt': renewalFailedAt?.toUtc().toIso8601String(),
  };
}

/// Persists the [StoredSession] (and so the refresh token).
abstract interface class SessionStore {
  Future<StoredSession?> read();
  Future<void> write(StoredSession session);
  Future<void> clear();
}

/// Keeps the session in Android Keystore-backed secure storage
/// (AES-GCM data key wrapped by a Keystore key).
class SecureSessionStore implements SessionStore {
  SecureSessionStore([FlutterSecureStorage? storage])
    : _storage = storage ?? appSecureStorage;

  static const _keyName = 'pesaclarity.auth.session.v1';

  final FlutterSecureStorage _storage;

  @override
  Future<StoredSession?> read() async {
    final raw = await _storage.read(key: _keyName);
    if (raw == null) return null;
    try {
      return StoredSession.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      // A damaged entry is useless; start signed out.
      await clear();
      return null;
    }
  }

  @override
  Future<void> write(StoredSession session) =>
      _storage.write(key: _keyName, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _keyName);
}
