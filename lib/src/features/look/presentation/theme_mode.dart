import 'package:material_ui/material_ui.dart' show ThemeMode;

import '../../../domain/look/look_settings.dart';

/// The app's [ThemeMode] for [choice].
ThemeMode themeModeFor(ThemeChoice choice) => switch (choice) {
  ThemeChoice.system => ThemeMode.system,
  ThemeChoice.light => ThemeMode.light,
  ThemeChoice.dark => ThemeMode.dark,
};
