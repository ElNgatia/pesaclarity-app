import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/balance_visibility.dart';
import '../../../core/time/clock.dart';
import '../../../data/database/database_providers.dart';
import '../data/biometric_authenticator.dart';
import '../data/key_vault.dart';
import '../data/screen_capture_blocker.dart';
import '../data/secure_store.dart';
import '../domain/lock_settings.dart';
import '../domain/unlock_delay.dart';

enum LockStatus {
  /// Reading lock settings; nothing from the database is shown yet.
  loading,

  /// A PIN is set and the person has not unlocked yet.
  locked,

  /// The database key is released.
  unlocked,

  /// The secure storage could not be read: the lock settings, the PIN
  /// record or the database key.
  failed,
}

/// What the app lock knows right now. The key itself is never part of it.
final class AppLockState {
  const AppLockState({
    required this.status,
    this.settings = const LockSettings(),
    this.attempts = const PinAttempts(),
    this.keyReleased = false,
    this.failedRetries = 0,
  });

  final LockStatus status;
  final LockSettings settings;
  final PinAttempts attempts;

  /// Whether the database key has been released since the app started. It
  /// stays true when the app locks again on return from the background.
  final bool keyReleased;

  /// How many times Try again has failed since the secure storage last
  /// opened in this run. Until it has, the failure screen offers only Try
  /// again, so a passing glitch cannot lead anyone to erase records that
  /// would have opened a minute later.
  final int failedRetries;

  AppLockState copyWith({
    LockStatus? status,
    LockSettings? settings,
    PinAttempts? attempts,
    bool? keyReleased,
    int? failedRetries,
  }) => AppLockState(
    status: status ?? this.status,
    settings: settings ?? this.settings,
    attempts: attempts ?? this.attempts,
    keyReleased: keyReleased ?? this.keyReleased,
    failedRetries: failedRetries ?? this.failedRetries,
  );
}

/// The outcome of a PIN try.
enum PinCheck { correct, wrong, waiting }

/// Locks and unlocks the app, and releases the database key on unlock.
class AppLockController extends Notifier<AppLockState> {
  String? _key;
  DateTime? _backgroundedAt;
  int _failedRetries = 0;

  KeyVault get _vault => ref.read(keyVaultProvider);
  DateTime _now() => ref.read(clockProvider)();

  @override
  AppLockState build() {
    final listener = AppLifecycleListener(onStateChange: _onLifecycle);
    ref.onDispose(listener.dispose);
    unawaited(_load());
    return const AppLockState(status: LockStatus.loading);
  }

  /// Reads the lock settings again after a failure.
  Future<void> retry() async {
    state = AppLockState(
      status: LockStatus.loading,
      failedRetries: _failedRetries,
    );
    await _load();
    if (state.status == LockStatus.failed) {
      state = state.copyWith(failedRetries: ++_failedRetries);
    }
  }

  Future<void> _load() async {
    try {
      final settings = await _applyScreenCaptureSetting(
        await _vault.readSettings(),
      );
      final attempts = await _vault.readAttempts();
      if (settings.pinSet) {
        _failedRetries = 0;
        state = AppLockState(
          status: LockStatus.locked,
          settings: settings,
          attempts: attempts,
        );
        return;
      }
      final key = await _vault.readOrCreateOpenKey();
      _release(key, settings);
      _failedRetries = 0;
      state = AppLockState(
        status: LockStatus.unlocked,
        settings: settings,
        keyReleased: true,
      );
    } catch (error, stack) {
      _fail(error, stack);
    }
  }

  void _fail(Object error, StackTrace stack) {
    debugPrint('The secure storage could not be read: $error\n$stack');
    state = AppLockState(
      status: LockStatus.failed,
      failedRetries: _failedRetries,
    );
  }

  /// At startup, lets screenshots through when the person has allowed them.
  ///
  /// The window starts blocked (`MainActivity.kt`) and is left that way
  /// otherwise. When the phone does not open up, [settings] come back as
  /// blocked, so the switch shows what is in force.
  Future<LockSettings> _applyScreenCaptureSetting(LockSettings settings) async {
    if (!settings.allowScreenCapture) return settings;
    if (!ref.read(canBlockScreenCaptureProvider)) return settings;
    final blocker = ref.read(screenCaptureBlockerProvider);
    final allowed = await blocker.setAllowed(true);
    return allowed ? settings : settings.copyWith(allowScreenCapture: false);
  }

  void _release(String key, LockSettings settings) {
    _key = key;
    ref.read(releasedDatabaseKeyProvider).release(key);
    ref.read(balancesHiddenProvider.notifier).set(settings.hideBalancesOnOpen);
  }

  /// When the next PIN try is allowed, or null if it is allowed now.
  DateTime? get retryAt {
    final at = state.attempts.retryAt;
    return at != null && at.isAfter(_now()) ? at : null;
  }

  /// Checks [pin], counting wrong tries toward the growing wait.
  ///
  /// Unlocks the app when it is locked and the PIN is right. While locked,
  /// a PIN record or count of tries that cannot be read or saved fails app
  /// lock as at start, and the failure screen shows.
  Future<PinCheck> enterPin(String pin) async {
    if (retryAt != null) return PinCheck.waiting;
    if (state.status != LockStatus.locked) return _checkPin(pin);
    try {
      return await _checkPin(pin);
    } catch (error, stack) {
      _fail(error, stack);
      return PinCheck.wrong;
    }
  }

  Future<PinCheck> _checkPin(String pin) async {
    final key = await _vault.unlockWithPin(pin);
    if (key == null) {
      final failed = state.attempts.failed + 1;
      final delay = unlockDelayAfter(failed);
      final attempts = PinAttempts(
        failed: failed,
        retryAt: delay == Duration.zero ? null : _now().add(delay),
      );
      await _vault.writeAttempts(attempts);
      state = state.copyWith(attempts: attempts);
      return PinCheck.wrong;
    }
    await _vault.clearAttempts();
    if (state.status == LockStatus.locked) _release(key, state.settings);
    state = state.copyWith(
      status: LockStatus.unlocked,
      attempts: const PinAttempts(),
      keyReleased: true,
    );
    return PinCheck.correct;
  }

  /// Shows the biometric prompt if fingerprint unlock is on; true on unlock.
  ///
  /// A copy of the key that cannot be read fails app lock, as at start.
  Future<bool> unlockWithBiometric() async {
    if (state.status != LockStatus.locked) return false;
    if (!state.settings.biometricEnabled) return false;
    if (!await ref.read(biometricAuthenticatorProvider).authenticate()) {
      return false;
    }
    final String? key;
    try {
      key = await _vault.readBiometricKey();
      if (key == null || state.status != LockStatus.locked) return false;
      await _vault.clearAttempts();
    } catch (error, stack) {
      if (state.status == LockStatus.locked) _fail(error, stack);
      return false;
    }
    _release(key, state.settings);
    state = state.copyWith(
      status: LockStatus.unlocked,
      attempts: const PinAttempts(),
      keyReleased: true,
    );
    return true;
  }

  /// Turns the lock on with [pin], or changes the PIN if it is already on.
  Future<void> setPin(String pin) async {
    await _vault.setPin(pin, _requireKey());
    await _saveSettings(state.settings.copyWith(pinSet: true));
    state = state.copyWith(attempts: const PinAttempts());
  }

  /// Turns the lock off. Call after the person confirms their PIN.
  Future<void> removePin() async {
    await _vault.removePin(_requireKey());
    await _saveSettings(
      state.settings.copyWith(pinSet: false, biometricEnabled: false),
    );
  }

  /// Turns fingerprint unlock on or off. Turning it on asks for a
  /// fingerprint first; returns whether the setting changed.
  Future<bool> setBiometricEnabled(bool enabled) async {
    if (enabled) {
      if (!state.settings.pinSet) return false;
      if (!await ref.read(biometricAuthenticatorProvider).authenticate()) {
        return false;
      }
      await _vault.enableBiometric(_requireKey());
    } else {
      await _vault.disableBiometric();
    }
    await _saveSettings(state.settings.copyWith(biometricEnabled: enabled));
    return true;
  }

  Future<void> setLockAfter(Duration lockAfter) =>
      _saveSettings(state.settings.copyWith(lockAfter: lockAfter));

  Future<void> setHideBalancesOnOpen(bool hide) async {
    await _saveSettings(state.settings.copyWith(hideBalancesOnOpen: hide));
    ref.read(balancesHiddenProvider.notifier).set(hide);
  }

  /// Allows or blocks screenshots and screen recording of the app, at once.
  ///
  /// Returns whether the phone took the change. When it does not, the
  /// setting ends up blocked either way: an allow is put back, and a block
  /// still holds from the next start.
  Future<bool> setAllowScreenCapture(bool allow) async {
    // Where the app cannot block them there is nothing to switch.
    if (!ref.read(canBlockScreenCaptureProvider)) return false;
    final blocker = ref.read(screenCaptureBlockerProvider);
    // Saved before the window changes, so a block is kept even if the app
    // stops here.
    await _saveSettings(state.settings.copyWith(allowScreenCapture: allow));
    final taken = await blocker.setAllowed(allow);
    if (allow && !taken) {
      await _saveSettings(state.settings.copyWith(allowScreenCapture: false));
    }
    return taken;
  }

  Future<void> _saveSettings(LockSettings settings) async {
    await _vault.writeSettings(settings);
    state = state.copyWith(settings: settings);
  }

  String _requireKey() {
    final key = _key;
    if (key == null || state.status != LockStatus.unlocked) {
      throw StateError('Unlock the app first');
    }
    return key;
  }

  void _onLifecycle(AppLifecycleState lifecycle) {
    switch (lifecycle) {
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        _backgroundedAt ??= _now();
      case AppLifecycleState.resumed:
        final since = _backgroundedAt;
        _backgroundedAt = null;
        if (since != null) _onReturn(_now().difference(since));
      case AppLifecycleState.inactive || AppLifecycleState.detached:
        break;
    }
  }

  void _onReturn(Duration away) {
    if (state.status != LockStatus.unlocked) return;
    final settings = state.settings;
    if (away < settings.lockAfter) return;
    ref.read(balancesHiddenProvider.notifier).set(settings.hideBalancesOnOpen);
    if (settings.pinSet) state = state.copyWith(status: LockStatus.locked);
  }
}

final keyVaultProvider = Provider<KeyVault>(
  (ref) => KeyVault(ref.watch(secureStoreProvider)),
);

final appLockControllerProvider =
    NotifierProvider<AppLockController, AppLockState>(AppLockController.new);
