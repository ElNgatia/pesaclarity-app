import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'src/app.dart';
import 'src/core/perf/startup_timeline.dart';
import 'src/data/database/connection.dart';
import 'src/data/database/database_providers.dart';
import 'src/domain/spaces/space.dart';
import 'src/features/ask/model/slm_model_licence.dart';
import 'src/features/backup/application/restore_after_setup.dart';
import 'src/features/backup/data/restore_after_setup_store.dart';
import 'src/features/look/application/look_providers.dart';
import 'src/features/security/data/secure_store.dart';
import 'src/features/spaces/data/space_files.dart';

Future<void> main() async {
  StartupTimeline.start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  // Ask's money models' licence, on the licences page.
  registerSlmLicence();
  unawaited(
    binding.waitUntilFirstFrameRasterized.then(
      (_) => StartupTimeline.mark('first frame'),
    ),
  );
  await startApp();
}

/// Reads what the first frame needs and runs the app in a new provider
/// scope. Called again after Delete all my data, which starts the app
/// afresh at setup with nothing of the old scope left.
Future<void> startApp() async {
  // The space to open and the look, read before the first frame so the
  // lock screen already has the look, and whether Backup and restore opens
  // after setup. Each waits on the platform (files and the keystore), so
  // they are read at once.
  final (choice, lastSpace, look, restore) = await (
    readOpenSpaceChoice(),
    readActiveSpaceId(),
    readStartupLook(FlutterSecureStore()),
    const RestoreAfterSetupStore().read(),
  ).wait;
  final spaceId = spaceToOpen(choice, lastSpace);
  StartupTimeline.mark('look read');
  runApp(
    ProviderScope(
      // A new key each start, so a restart replaces the old scope.
      key: UniqueKey(),
      overrides: [
        appRestarterProvider.overrideWithValue(
          const RebuildingAppRestarter(startApp),
        ),
        activeSpaceIdProvider.overrideWith(() => ActiveSpaceId(spaceId)),
        openSpaceChoiceProvider.overrideWith(() => OpenSpaceChoice(choice)),
        spaceQuestionProvider.overrideWith(
          () => SpaceQuestion(choice == askForSpace),
        ),
        startupLookProvider.overrideWithValue(look),
        restoreAfterSetupProvider.overrideWith(
          () => RestoreAfterSetup(restore),
        ),
      ],
      child: const PesaClarityApp(),
    ),
  );
}
