// The profile photo for the screenshots and the accessibility check: on
// Profile's top card, in its sheet, and on the Personal row in Your spaces,
// with a made-up drawn face and a made-up name.
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/database_providers.dart';
import 'package:pesaclarity/src/data/repositories/app_settings_repository.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/auth/application/auth_controller.dart';
import 'package:pesaclarity/src/features/auth/domain/auth_models.dart';
import 'package:pesaclarity/src/features/currency/application/currency_controller.dart';
import 'package:pesaclarity/src/features/home/presentation/home_screen.dart';
import 'package:pesaclarity/src/features/profile/application/profile_photo.dart';
import 'package:pesaclarity/src/features/profile/presentation/profile_screen.dart';
import 'package:pesaclarity/src/features/security/application/device_integrity_providers.dart';
import 'package:pesaclarity/src/features/security/data/device_integrity_checker.dart';
import 'package:pesaclarity/src/features/security/domain/device_integrity.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/features/spaces/presentation/spaces_sheet.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';

import '../helpers/fake_app_lock.dart';
import '../helpers/test_app.dart';
import 'harness.dart';

/// A made-up face: a head and shoulders drawn on a warm background.
Future<Uint8List> madeUpFace() async {
  const size = 600.0;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    const ui.Rect.fromLTWH(0, 0, size, size),
    ui.Paint()
      ..shader = ui.Gradient.linear(
        ui.Offset.zero,
        const ui.Offset(0, size),
        const [ui.Color(0xFFD8C4A8), ui.Color(0xFFBDB2A0)],
      ),
  );
  canvas.drawCircle(
    const ui.Offset(150, 110),
    170,
    ui.Paint()..color = const ui.Color(0xFFC3D6CC),
  );
  final skin = ui.Paint()..color = const ui.Color(0xFF8B5A3C);
  canvas.drawOval(
    const ui.Rect.fromLTWH(160, 430, 280, 260),
    ui.Paint()..color = const ui.Color(0xFF2E4A62),
  );
  canvas.drawRect(const ui.Rect.fromLTWH(270, 340, 60, 100), skin);
  canvas.drawCircle(
    const ui.Offset(300, 230),
    125,
    ui.Paint()..color = const ui.Color(0xFF221E1C),
  );
  canvas.drawCircle(const ui.Offset(300, 280), 112, skin);
  final eye = ui.Paint()..color = const ui.Color(0xFF221E1C);
  canvas.drawCircle(const ui.Offset(258, 280), 10, eye);
  canvas.drawCircle(const ui.Offset(342, 280), 10, eye);
  final image = await recorder.endRecording().toImage(
    size.toInt(),
    size.toInt(),
  );
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}

class _SignedIn extends AuthController {
  @override
  Future<AccountSession?> build() async => const AccountSession(
    accountId: 'acc-test',
    deviceId: 'dev-test',
    method: SignInMethod.google,
    displayName: 'Wanjiru Otieno',
  );
}

class _CleanPhone implements DeviceIntegrityChecker {
  const _CleanPhone();

  @override
  Future<DeviceIntegrityReport> check() async => DeviceIntegrityReport.clean;
}

/// [home] with the profile photo kept (when [photo]) and a made-up shop as
/// a second space, inside [wrap] (the app as screenshots draw it).
Future<void> pumpWithPhoto(
  WidgetTester tester,
  Widget home, {
  required Widget Function(Widget) wrap,
  bool photo = true,
  List<Override> overrides = const [],
}) async {
  final db = openTestDatabase();
  final face = photo ? await tester.runAsync(madeUpFace) : null;
  await tester.runAsync(
    () => DriftAppSettingsRepository(db).writeJson(
      SpacesController.settingsKey,
      spacesToJson([
        Space.personal,
        const Space(
          id: 'shop1',
          name: 'Mama Pendo Shop',
          kind: SpaceKind.business,
        ),
      ]),
    ),
  );
  final container = ProviderContainer(
    overrides: [
      ...appLockOverrides(),
      appDatabaseProvider.overrideWithValue(db),
      personalDatabaseProvider.overrideWithValue(db),
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 20, 9)),
      deviceRegionProvider.overrideWithValue('KE'),
      authControllerProvider.overrideWith(_SignedIn.new),
      deviceIntegrityCheckerProvider.overrideWithValue(const _CleanPhone()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  if (face != null) {
    await tester.runAsync(
      () => container.read(profilePhotoProvider.notifier).keep(face),
    );
  }
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: wrap(home)),
  );
  await settleFrames(tester);
  await tester.pumpAndSettle();
  // Let the photo decode.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

/// Opens Profile's photo sheet.
Future<void> openPhotoSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('profile-photo')));
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

/// Opens Your spaces over Home.
Future<void> openSpaces(WidgetTester tester) async {
  unawaited(showSpaces(tester.element(find.byType(HomeScreen))));
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  screenshot('profile-photo', (tester) async {
    await pumpWithPhoto(tester, const ProfileScreen(), wrap: shotApp);
    await snap(tester);
  });

  screenshot('profile-no-photo', (tester) async {
    await pumpWithPhoto(
      tester,
      const ProfileScreen(),
      wrap: shotApp,
      photo: false,
    );
    await snap(tester);
  });

  screenshot('photo-sheet-change', (tester) async {
    await pumpWithPhoto(tester, const ProfileScreen(), wrap: shotApp);
    await openPhotoSheet(tester);
    await snap(tester);
  });

  screenshot('photo-sheet-pick', (tester) async {
    await pumpWithPhoto(
      tester,
      const ProfileScreen(),
      wrap: shotApp,
      photo: false,
    );
    await openPhotoSheet(tester);
    await snap(tester);
  });

  screenshot('home-photo', (tester) async {
    await pumpWithPhoto(
      tester,
      tabShell(const HomeScreen(), tabs: personalTabs, index: 0),
      wrap: shotApp,
    );
    await snap(tester);
  });

  screenshot('spaces-photo', (tester) async {
    await pumpWithPhoto(
      tester,
      tabShell(const HomeScreen(), tabs: personalTabs, index: 0),
      wrap: shotApp,
    );
    await openSpaces(tester);
    await snap(tester);
  });
}
