import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'features/app_status/presentation/update_check_sheet.dart';
import 'features/app_status/presentation/update_required_screen.dart';
import 'features/auth/presentation/keep_session_fresh.dart';
import 'features/backup/presentation/backup_when_online.dart';
import 'features/categoriser/presentation/learn_when_due.dart';
import 'features/crash_reports/presentation/crash_reports_on_start.dart';
import 'features/firefly/presentation/firefly_when_online.dart';
import 'features/look/application/look_providers.dart';
import 'features/look/presentation/field_style_theme.dart';
import 'features/look/presentation/theme_mode.dart';
import 'features/reminders/presentation/reminder_taps_on_start.dart';
import 'features/security/presentation/lock_screen.dart';
import 'features/sharing/presentation/group_sync_when_open.dart';
import 'routing/app_router.dart';
import 'shared/accessibility.dart';
import 'shared/widgets/amounts_hidden.dart';
import 'theme/app_theme.dart';

/// Root widget.
class PesaClarityApp extends ConsumerWidget {
  const PesaClarityApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // From the first frame: the copy read at startup until the saved look
    // is read after unlock. The usual is to follow the phone.
    final look = ref.watch(currentLookProvider);
    final themes = AppTheme.forAccent(look.accent);
    return MaterialApp.router(
      title: 'Pesa Clarity',
      debugShowCheckedModeBanner: false,
      theme: themes.light,
      darkTheme: themes.dark,
      // When the phone asks for more contrast: stronger text and edges.
      highContrastTheme: themes.lightHighContrast,
      highContrastDarkTheme: themes.darkHighContrast,
      themeMode: themeModeFor(look.theme),
      routerConfig: ref.watch(appRouterProvider),
      builder: (context, child) => Theme(
        // Less motion and larger text, when the phone asks for them.
        data: accessibleTheme(context, Theme.of(context)),
        child: AmountsHiddenScope(
          child: FieldStyleTheme(
            // A verified "update required" notice covers everything.
            child: UpdateRequiredGate(
              child: AppLockGate(
                child: KeepSessionFresh(
                  child: BackupWhenOnline(
                    child: FireflyWhenOnline(
                      child: GroupSyncWhenOpen(
                        child: LearnWhenDue(
                          child: AskBeforeUpdateCheck(
                            child: CrashReportsOnStart(
                              child: ReminderTapsOnStart(child: child!),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
