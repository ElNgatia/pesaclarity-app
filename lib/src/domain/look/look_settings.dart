import 'accent.dart';

/// Light or dark: as the phone is set, or always one of them.
enum ThemeChoice {
  system('System'),
  light('Light'),
  dark('Dark');

  const ThemeChoice(this.label);

  final String label;
}

/// How text fields are drawn across the app.
enum FieldStyle {
  underlined('Underlined'),
  boxed('Boxed');

  const FieldStyle(this.label);

  final String label;
}

/// How the app looks, the same in every space.
class LookSettings {
  const LookSettings({
    this.theme = ThemeChoice.system,
    this.fields = FieldStyle.underlined,
    this.accent = Accent.red,
  });

  final ThemeChoice theme;
  final FieldStyle fields;

  /// The accent colour as picked, 0xRRGGBB; each theme draws a safe shade
  /// of it ([AccentShades]).
  final int accent;

  /// The accent's name: a preset's, or its colour code.
  String get accentLabel =>
      AccentPreset.of(accent)?.label ?? Accent.toHex(accent);

  LookSettings copyWith({
    ThemeChoice? theme,
    FieldStyle? fields,
    int? accent,
  }) => LookSettings(
    theme: theme ?? this.theme,
    fields: fields ?? this.fields,
    accent: accent ?? this.accent,
  );

  Map<String, Object?> toJson() => {
    'theme': theme.name,
    'fields': fields.name,
    'accent': Accent.toHex(accent),
  };

  static LookSettings fromJson(Map<String, Object?>? json) => LookSettings(
    theme:
        ThemeChoice.values.where((t) => t.name == json?['theme']).firstOrNull ??
        ThemeChoice.system,
    fields:
        FieldStyle.values.where((f) => f.name == json?['fields']).firstOrNull ??
        FieldStyle.underlined,
    // Settings saved before there was a choice of colour read as red.
    accent: switch (json?['accent']) {
      final String hex => Accent.parseHex(hex) ?? Accent.red,
      _ => Accent.red,
    },
  );
}
