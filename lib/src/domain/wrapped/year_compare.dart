import 'money_type.dart';
import 'year_figures.dart';

/// What "Compare with a friend" swaps by QR code: the money type and a few
/// whole percents and a count, never an amount or a name.
class YearCompareCard {
  const YearCompareCard({
    required this.type,
    required this.keptPercent,
    required this.familyPercent,
    required this.billPercent,
    required this.weekendPercent,
    required this.cashPercent,
    required this.noSpendDays,
  });

  /// The card for a year's [figures].
  factory YearCompareCard.of(YearFigures figures) {
    int percent(double share) => (share * 100).round().clamp(0, 100);
    final p = figures.pattern;
    return YearCompareCard(
      type: figures.moneyType.type,
      keptPercent: figures.keptPercent,
      familyPercent: percent(p.familyShare),
      billPercent: percent(p.billShare),
      weekendPercent: percent(p.weekendShare),
      cashPercent: percent(p.cashShare),
      noSpendDays: figures.noSpendDays.clamp(0, 366),
    );
  }

  /// The start of every code, with its version: a later version gets a
  /// new prefix, and this one reads only its own.
  static const prefix = 'pcyear1:';

  final MoneyType type;

  /// Of money in, what was kept; null with nothing in.
  final int? keptPercent;
  final int familyPercent;
  final int billPercent;
  final int weekendPercent;
  final int cashPercent;
  final int noSpendDays;

  /// The QR code's text, e.g. `pcyear1:provider.12.30.18.41.9.44`. A year
  /// with nothing in has `-` for kept.
  String encode() =>
      '$prefix${[type.name, keptPercent?.toString() ?? '-', familyPercent, billPercent, weekendPercent, cashPercent, noSpendDays].join('.')}';

  /// The card in [text], or null when it is not one this version reads:
  /// another prefix, the wrong number of parts, an unknown type or a
  /// number out of range.
  static YearCompareCard? decode(String? text) {
    if (text == null) return null;
    final t = text.trim();
    if (t.length > 64 || !t.startsWith(prefix)) return null;
    final parts = t.substring(prefix.length).split('.');
    if (parts.length != 7) return null;
    final type = MoneyType.values.where((m) => m.name == parts[0]).firstOrNull;
    int? number(String s, int max) {
      if (!RegExp(r'^\d{1,3}$').hasMatch(s)) return null;
      final n = int.parse(s);
      return n <= max ? n : null;
    }

    final kept = parts[1] == '-' ? -1 : number(parts[1], 100);
    final shares = [for (final s in parts.sublist(2, 6)) number(s, 100)];
    final days = number(parts[6], 366);
    if (type == null || kept == null || days == null || shares.contains(null)) {
      return null;
    }
    return YearCompareCard(
      type: type,
      keptPercent: kept < 0 ? null : kept,
      familyPercent: shares[0]!,
      billPercent: shares[1]!,
      weekendPercent: shares[2]!,
      cashPercent: shares[3]!,
      noSpendDays: days,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is YearCompareCard && other.encode() == encode();

  @override
  int get hashCode => encode().hashCode;
}

/// Two to three lines on what [mine] and [theirs] have in common and where
/// they differ, in words and whole percents only.
List<String> compareLines(YearCompareCard mine, YearCompareCard theirs) {
  final lines = <String>[];
  if (mine.type == theirs.type) {
    lines.add('You are both ${mine.type.label}.');
  }
  if ((mine.keptPercent, theirs.keptPercent) case (final a?, final b?)) {
    lines.add(
      (a - b).abs() <= 5
          ? 'You both kept about ${((a + b) / 2).round()}% of money in.'
          : a > b
          ? 'You kept $a% of money in, your friend $b%.'
          : 'Your friend kept $b% of money in, you $a%.',
    );
  }
  final shares = [
    ('weekends', mine.weekendPercent, theirs.weekendPercent),
    ('family', mine.familyPercent, theirs.familyPercent),
    ('bills', mine.billPercent, theirs.billPercent),
    ('cash', mine.cashPercent, theirs.cashPercent),
  ]..sort((x, y) => (y.$2 - y.$3).abs().compareTo((x.$2 - x.$3).abs()));
  final (what, a, b) = shares.first;
  if ((a - b).abs() >= 10) {
    lines.add(
      a > b
          ? 'More of your spending went on $what: $a% against $b%.'
          : 'More of your friend\'s spending went on $what: $b% against $a%.',
    );
  } else {
    lines.add('You spend alike on $what: $a% and $b%.');
  }
  if (lines.length < 3) {
    final (x, y) = (mine.noSpendDays, theirs.noSpendDays);
    lines.add(
      (x - y).abs() <= 7
          ? 'You both had about ${((x + y) / 2).round()} days with nothing spent.'
          : 'No-spend days: you $x, your friend $y.',
    );
  }
  return lines.take(3).toList();
}
