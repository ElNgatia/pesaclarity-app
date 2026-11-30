import 'dart:math' as math;

/// The accent colour: the main button, the lead card, selection and links.
///
/// Kept as a 0xRRGGBB value. The person's pick is kept as they made it; each
/// theme draws a safe shade of it ([AccentShades]), so text on and around it
/// stays readable. Problems never take it: they stay red, with an icon and
/// words.
abstract final class Accent {
  /// Brand red, the accent until someone picks another.
  static const red = 0xC8102E;

  /// `#RRGGBB` for [rgb], in capitals.
  static String toHex(int rgb) =>
      '#${(rgb & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

  /// The colour in [text]: six hex digits, with or without a leading `#`;
  /// null for anything else.
  static int? parseHex(String text) {
    final match = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(text.trim());
    return match == null ? null : int.parse(match.group(1)!, radix: 16);
  }
}

/// The five ready colours on the Look sheet.
enum AccentPreset {
  red('Red', Accent.red),
  green('Green', 0x15803D),
  blue('Blue', 0x1D4ED8),
  purple('Purple', 0x6D28D9),
  teal('Teal', 0x0F766E);

  const AccentPreset(this.label, this.rgb);

  final String label;
  final int rgb;

  /// The preset whose colour is [rgb], if there is one.
  static AccentPreset? of(int rgb) =>
      values.where((p) => p.rgb == rgb).firstOrNull;
}

/// Surface colours the accent is measured against.
abstract final class AccentSurfaces {
  static const lightPage = 0xF5F5F5;
  static const lightCard = 0xFFFFFF;
  static const white = 0xFFFFFF;
  static const darkSheet = 0x262626;
  static const darkField = 0x222222;
  static const darkCard = 0x1C1C1C;
  static const darkPage = 0x121212;
  static const darkHcPage = 0x0A0A0A;

  static const light = [lightPage, lightCard];
  static const dark = [darkSheet, darkField, darkCard, darkPage, darkHcPage];
}

/// WCAG contrast sums for 0xRRGGBB colours.
abstract final class Contrast {
  static double luminance(int rgb) {
    double channel(int shift) {
      final c = ((rgb >> shift) & 0xFF) / 255;
      return c <= 0.04045
          ? c / 12.92
          : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
    }

    return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0);
  }

  static double ratio(int a, int b) {
    final la = luminance(a);
    final lb = luminance(b);
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  /// The lowest ratio of [rgb] against any of [surfaces].
  static double worst(int rgb, List<int> surfaces) =>
      surfaces.map((s) => ratio(rgb, s)).reduce(math.min);

  /// [ratio] as people read it: one decimal, rounded down, so 4.49 never
  /// shows as 4.5.
  static String label(double ratio) =>
      '${((ratio * 10).floor() / 10).toStringAsFixed(1)}:1';
}

/// Hue (0–360), saturation and lightness (0–1).
typedef Hsl = ({double h, double s, double l});

Hsl rgbToHsl(int rgb) {
  final r = ((rgb >> 16) & 0xFF) / 255;
  final g = ((rgb >> 8) & 0xFF) / 255;
  final b = (rgb & 0xFF) / 255;
  final hi = math.max(r, math.max(g, b));
  final lo = math.min(r, math.min(g, b));
  final l = (hi + lo) / 2;
  if (hi == lo) return (h: 0, s: 0, l: l);
  final d = hi - lo;
  final s = l > 0.5 ? d / (2 - hi - lo) : d / (hi + lo);
  final double h;
  if (hi == r) {
    h = ((g - b) / d + (g < b ? 6 : 0)) * 60;
  } else if (hi == g) {
    h = ((b - r) / d + 2) * 60;
  } else {
    h = ((r - g) / d + 4) * 60;
  }
  return (h: h, s: s, l: l);
}

int hslToRgb(Hsl hsl) {
  final (:h, :s, :l) = hsl;
  final c = (1 - (2 * l - 1).abs()) * s;
  final x = c * (1 - ((h / 60) % 2 - 1).abs());
  final m = l - c / 2;
  final (r, g, b) = switch (h % 360) {
    < 60 => (c, x, 0.0),
    < 120 => (x, c, 0.0),
    < 180 => (0.0, c, x),
    < 240 => (0.0, x, c),
    < 300 => (x, 0.0, c),
    _ => (c, 0.0, x),
  };
  int channel(double v) => ((v + m) * 255).round().clamp(0, 255);
  return (channel(r) << 16) | (channel(g) << 8) | channel(b);
}

/// The shades of one accent pick that each theme draws.
class AccentShades {
  const AccentShades._({
    required this.pick,
    required this.light,
    required this.darkText,
    required this.darkFill,
  });

  factory AccentShades.of(int pick) {
    final rgb = pick & 0xFFFFFF;
    if (rgb == Accent.red) return _brand;
    return AccentShades._(
      pick: rgb,
      light: _lightShade(rgb),
      darkText: _darkText(rgb),
      darkFill: _darkFill(rgb),
    );
  }

  /// Brand red keeps the brand tokens: the same red as a fill in both
  /// themes, and its tuned brighter red for text on dark.
  static const _brand = AccentShades._(
    pick: Accent.red,
    light: Accent.red,
    darkText: 0xFF4D6A,
    darkFill: Accent.red,
  );

  /// What the person picked.
  final int pick;

  /// Light and light high contrast: the fill, text and links, at least 4.5:1
  /// on the page and the card, with white text 4.5:1 on it.
  final int light;

  /// Dark: links, selection and other text, at least 4.5:1 on every dark
  /// surface.
  final int darkText;

  /// Dark: the main button and the lead card, with white text 4.5:1 on it,
  /// and at least 3:1 against the card when the pick was darker than that.
  final int darkFill;

  /// The step the lightness moves by while finding a safe shade.
  static const _step = 0.005;

  static int _walk(int rgb, double by, bool Function(int) safe) {
    var hsl = rgbToHsl(rgb);
    var out = rgb;
    while (!safe(out)) {
      final l = (hsl.l + by).clamp(0.0, 1.0);
      if (l == hsl.l) break;
      hsl = (h: hsl.h, s: hsl.s, l: l);
      out = hslToRgb(hsl);
    }
    return out;
  }

  static int _lightShade(int rgb) =>
      _walk(rgb, -_step, (c) => Contrast.worst(c, AccentSurfaces.light) >= 4.5);

  static int _darkText(int rgb) =>
      _walk(rgb, _step, (c) => Contrast.worst(c, AccentSurfaces.dark) >= 4.5);

  static int _darkFill(int rgb) {
    bool whiteReads(int c) => Contrast.ratio(c, AccentSurfaces.white) >= 4.5;
    if (!whiteReads(rgb)) return _walk(rgb, -_step, whiteReads);
    if (Contrast.ratio(rgb, AccentSurfaces.darkCard) >= 3) return rgb;
    // A very dark pick would vanish into the card: lighten it until it
    // stands out, never past where white text stops reading.
    var last = rgb;
    final lighter = _walk(rgb, _step, (c) {
      if (!whiteReads(c)) return true;
      last = c;
      return Contrast.ratio(c, AccentSurfaces.darkCard) >= 3;
    });
    return whiteReads(lighter) ? lighter : last;
  }
}

/// What the Colour page says about a pick under its preview.
abstract final class AccentAdvice {
  /// The hue of the red that problems take, and of the warning amber.
  static final errorHue = rgbToHsl(0xC8102E).h;
  static final warningHue = rgbToHsl(0xB45309).h;

  /// The one line about the shade drawn for [pick] in light or [dark]:
  /// how it was changed so text reads, or that it needed no change.
  static String shadeLine(int pick, {required bool dark}) {
    final shades = AccentShades.of(pick);
    final shade = dark ? shades.darkText : shades.light;
    final ratio = Contrast.label(
      dark
          ? Contrast.worst(shade, AccentSurfaces.dark)
          : Contrast.worst(shade, AccentSurfaces.light),
    );
    if (shade == shades.pick) return 'Text reads at $ratio. No change needed.';
    final way = Contrast.luminance(shade) > Contrast.luminance(shades.pick)
        ? 'lighter'
        : 'darker';
    return 'Made $way from ${Accent.toHex(shades.pick)} to '
        '${Accent.toHex(shade)} so text stays readable ($ratio).';
  }

  /// The degrees between two hues, the short way round.
  static double hueGap(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }

  /// A note when [pick] is close to the red problems take (within 20°) or
  /// the warning amber (within 15°); null otherwise, for brand red itself,
  /// and for greys, which have no hue to mix up.
  static String? nearNote(int pick) {
    final rgb = pick & 0xFFFFFF;
    if (rgb == Accent.red) return null;
    final hsl = rgbToHsl(rgb);
    if (hsl.s < 0.15) return null;
    if (hueGap(hsl.h, errorHue) <= 20) {
      return 'Close to the red for problems. Problems still show an icon '
          'and words.';
    }
    if (hueGap(hsl.h, warningHue) <= 15) {
      return 'Close to the amber for warnings. Warnings still show an icon '
          'and words.';
    }
    return null;
  }
}

/// Hue (0–360), saturation and value (0–1), as the Colour page's square and
/// hue slider set them.
typedef Hsv = ({double h, double s, double v});

Hsv rgbToHsv(int rgb) {
  final r = ((rgb >> 16) & 0xFF) / 255;
  final g = ((rgb >> 8) & 0xFF) / 255;
  final b = (rgb & 0xFF) / 255;
  final hi = math.max(r, math.max(g, b));
  final lo = math.min(r, math.min(g, b));
  final s = hi == 0 ? 0.0 : (hi - lo) / hi;
  return (h: rgbToHsl(rgb).h, s: s, v: hi);
}

int hsvToRgb(Hsv hsv) {
  final (:h, :s, :v) = hsv;
  final l = v * (1 - s / 2);
  final sl = (l == 0 || l == 1) ? 0.0 : (v - l) / math.min(l, 1 - l);
  return hslToRgb((h: h, s: sl, l: l));
}
