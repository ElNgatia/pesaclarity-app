import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/biometric_authenticator.dart';
import '../data/screen_capture_blocker.dart';

/// Whether this phone can offer fingerprint unlock; false until known.
final fingerprintUnlockAvailableProvider = Provider<bool>(
  (ref) => ref.watch(biometricAvailableProvider).value ?? false,
);

/// Whether the app offers the setting that blocks screenshots.
final offersScreenCaptureSettingProvider = Provider<bool>(
  (ref) => ref.watch(canBlockScreenCaptureProvider),
);
