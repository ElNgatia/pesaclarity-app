import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../core/money/money.dart';
import '../../../core/money/money_format.dart';
import '../../../domain/wrapped/money_type.dart';
import '../../../domain/wrapped/year_figures.dart';
import '../../../domain/wrapped/year_review.dart';
import '../../../theme/brand_tokens.dart';

/// What one card of the story shows: a summary a screen reader
/// reads in place of the picture, the picture and whether it waits for the
/// person (a quiz or a flip) before it moves on.
class WrapCardView {
  const WrapCardView({
    required this.summary,
    required this.body,
    this.waits = false,
  });

  final String summary;
  final Widget body;
  final bool waits;
}

/// The story's colours, the app's own: Pesa red, green, ink and amber,
/// each with a darker end for its gradient. White text reads on all.
const wrapPalette = [
  (BrandTokens.brand, Color(0xFF7A0A1C)),
  (Color(0xFF0A7A52), Color(0xFF054A31)),
  (Color(0xFF161616), Color(0xFF2E2E2E)),
  (BrandTokens.warning, Color(0xFF6E3205)),
];

/// The story's first colour, from the year's money type.
int wrapColourOf(MoneyType type) => switch (type) {
  MoneyType.provider || MoneyType.steadySaver => 1,
  MoneyType.billPayer || MoneyType.planner => 2,
  MoneyType.hustler || MoneyType.balancer => 3,
  MoneyType.weekendSpender || MoneyType.cashMover => 0,
};

const _monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July', //
  'August', 'September', 'October', 'November', 'December',
];

const _weekdayNames = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', //
  'Sunday',
];

String _kes(int minor) => formatMoney(Money(minor));

String _plural(int n, String one, [String? many]) =>
    '$n ${n == 1 ? one : many ?? '${one}s'}';

/// White text in the story's sizes. Big text keeps to one line, shrinking
/// to fit rather than breaking a word.
class WrapText extends StatelessWidget {
  const WrapText(
    this.text, {
    super.key,
    this.size = 16,
    this.weight = FontWeight.w600,
    this.big = false,
    this.color = Colors.white,
    this.align,
  });

  final String text;
  final double size;
  final FontWeight weight;
  final bool big;
  final Color color;
  final TextAlign? align;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: color,
      fontSize: size,
      fontWeight: weight,
      height: big ? 1.0 : 1.25,
      letterSpacing: big ? -1 : 0,
    );
    final child = Text(text, style: style, textAlign: align);
    if (!big) return child;
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: AlignmentDirectional.centerStart,
      child: child,
    );
  }
}

/// A number that counts up to [value] as the card opens, unless motion is
/// reduced.
class CountUp extends StatelessWidget {
  const CountUp(this.value, {super.key, required this.format, this.size = 52});

  final int value;
  final String Function(int) format;
  final double size;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<int>(
      tween: IntTween(begin: still ? value : 0, end: value),
      duration: still ? Duration.zero : const Duration(milliseconds: 1400),
      curve: Curves.easeOutCubic,
      builder: (context, v, _) =>
          WrapText(format(v), size: size, weight: FontWeight.w900, big: true),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: WrapText(text, size: 13, weight: FontWeight.w700),
      ),
    ),
  );
}

/// Bars that grow from nothing, the [highlight] one in white.
class _Bars extends StatelessWidget {
  const _Bars(this.values, this.labels, {this.highlight, this.height = 120});

  final List<int> values;
  final List<String> labels;
  final int? highlight;
  final double height;

  @override
  Widget build(BuildContext context) {
    final top = values.fold(1, math.max);
    final still = MediaQuery.disableAnimationsOf(context);
    return Column(
      children: [
        SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < values.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: still ? 1 : 0, end: 1),
                      duration: still
                          ? Duration.zero
                          : Duration(milliseconds: 700 + 60 * i),
                      curve: Curves.easeOutCubic,
                      builder: (context, t, _) => Container(
                        height: math.max(3, height * values[i] / top * t),
                        decoration: BoxDecoration(
                          color: i == highlight
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.4),
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final l in labels)
              Expanded(
                child: Text(
                  l,
                  textAlign: TextAlign.center,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Meter extends StatelessWidget {
  const _Meter(this.label, this.percent);

  final String label;
  final int percent;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          WrapText(label, size: 14),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              height: 16,
              color: Colors.white.withValues(alpha: 0.25),
              alignment: AlignmentDirectional.centerStart,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: still ? 1 : 0, end: 1),
                duration: still ? Duration.zero : const Duration(seconds: 1),
                builder: (context, t, _) => FractionallySizedBox(
                  widthFactor: (percent.clamp(0, 100) / 100) * t,
                  child: Container(color: Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of a summary box: a label and its value.
class WrapRow extends StatelessWidget {
  const WrapRow(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    // Side by side when both fit; with large text the value moves under
    // its label rather than breaking a word.
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      runSpacing: 2,
      children: [
        WrapText(label, size: 15, weight: FontWeight.w700),
        WrapText(
          value,
          size: 15,
          weight: FontWeight.w700,
          align: TextAlign.end,
        ),
      ],
    ),
  );
}

/// A dark box of rows.
class WrapBox extends StatelessWidget {
  const WrapBox({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.black.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(22),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  );
}

Widget _column(List<Widget> children) =>
    Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);

const _gap = SizedBox(height: 14);

String yearTitle(YearReview r) =>
    r.soFar ? 'Your ${r.year} so far' : 'Your ${r.year}';

WrapCardView introCard(YearReview r) {
  final hey = r.name == null ? 'Hey there' : 'Hey ${r.name}';
  final days = r.now.from.daysUntil(r.now.to);
  final line =
      '${_plural(r.now.transactions, 'transaction')}. '
      '${_plural(days, 'day')}. One very busy phone.';
  final big = r.soFar ? '${r.year} so far.' : '${r.year} was a lot.';
  return WrapCardView(
    summary: '$hey. $big $line',
    body: _column([
      WrapText(hey, size: 16),
      _gap,
      WrapText(big, size: 56, weight: FontWeight.w900, big: true),
      _gap,
      WrapText(line, size: 22, weight: FontWeight.w800),
      const SizedBox(height: 28),
      const WrapText("Let's look back at your year →", size: 16),
    ]),
  );
}

/// The quiz: three months to choose from. [answer] is the month chosen,
/// null until then.
WrapCardView quizCard(
  YearReview r, {
  required int? answer,
  required ValueChanged<int> onAnswer,
}) {
  final months = r.now.quizMonths!;
  final right = r.now.topMonth!;
  final rightName = _monthNames[right - 1];
  final spent = r.now.monthlyOutMinor[right - 1];
  final verdict = answer == null
      ? null
      : answer == right
      ? 'Yes! $rightName. You spent ${_kes(spent)}.'
      : 'Close, but it was $rightName: ${_kes(spent)}.';
  return WrapCardView(
    waits: answer == null,
    summary: verdict == null
        ? 'Quick one. Which month did you spend the most? Choose one.'
        : 'Which month did you spend the most? $verdict',
    body: _column([
      const WrapText('Quick one', size: 16),
      const SizedBox(height: 10),
      const WrapText(
        'Which month did you spend the most?',
        size: 22,
        weight: FontWeight.w800,
      ),
      const SizedBox(height: 18),
      for (final m in months)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _Choice(
            label: _monthNames[m - 1],
            state: answer == null
                ? null
                : m == right
                ? true
                : false,
            onTap: answer == null ? () => onAnswer(m) : null,
          ),
        ),
      if (verdict != null) ...[
        WrapText(verdict, size: 20, weight: FontWeight.w800),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: _Bars(r.now.monthlyOutMinor, [
            for (final n in _monthNames) n[0],
          ], highlight: right - 1),
        ),
      ],
    ]),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.state, this.onTap});

  final String label;

  /// Null before answering; then whether this is the right month.
  final bool? state;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final right = state ?? false;
    return Opacity(
      opacity: state == false ? 0.6 : 1,
      child: Material(
        color: right ? Colors.white : Colors.white.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Colors.white70, width: 2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            alignment: AlignmentDirectional.centerStart,
            child: WrapText(
              label,
              size: 18,
              weight: FontWeight.w700,
              color: right ? BrandTokens.text : Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

WrapCardView moneyInCard(YearReview r) {
  final now = r.now;
  final kept = now.keptPercent;
  final before = r.before;
  final keptBefore = kept == null ? null : before?.keptPercent;
  final change = r.inChangePercent;
  final line = switch (keptBefore) {
    _ when kept == null => '',
    null when kept > 0 => 'Every shilling kept is a choice. Nice work.',
    null => 'Next year, let some of it stay.',
    final b when kept > b && b > 0 && kept >= b * 2 =>
      "That's double last year. Whatever you did, keep doing it.",
    final b when kept > b => 'More than last year. Quiet progress counts.',
    final b when kept == b => 'Same as last year. Steady.',
    _ => 'Less than last year. A plan for next year can help.',
  };
  final inText = _kes(now.inMinor);
  return WrapCardView(
    summary:
        'In ${r.year} you brought in $inText'
        '${change == null ? '' : ', ${_changeWords(change)} on ${r.year - 1}'}. '
        '${kept == null ? '' : 'You kept $kept% of it'}'
        '${keptBefore == null ? '' : ', against $keptBefore% the year before'}'
        '${kept == null ? '' : '. $line'}',
    body: _column([
      WrapText('In ${r.year} you brought in', size: 16),
      CountUp(now.inMinor, format: _kes, size: 48),
      if (change != null) _Pill('${_arrow(change)} on ${r.year - 1}'),
      if (kept != null) ...[
        const SizedBox(height: 22),
        WrapText(
          'and you kept $kept% of it.',
          size: 22,
          weight: FontWeight.w800,
        ),
        ExcludeSemantics(
          child: _column([
            _Meter('${r.year}', kept),
            if (keptBefore != null) _Meter('${r.year - 1}', keptBefore),
          ]),
        ),
        const SizedBox(height: 22),
        WrapText(line, size: 16),
      ],
    ]),
  );
}

String _arrow(int change) => change >= 0 ? '▲ $change%' : '▼ ${change.abs()}%';

String _changeWords(int change) =>
    change >= 0 ? 'up $change%' : 'down ${change.abs()}%';

/// The money type, face down until [open].
WrapCardView moneyTypeCard(
  YearReview r, {
  required bool open,
  required VoidCallback onOpen,
}) {
  final pick = r.now.moneyType;
  final last = r.before?.moneyType.type;
  final why = _typeWhy(pick.type, r.now);
  final extra = [
    if (last != null)
      last == pick.type
          ? 'Same as ${r.year - 1}.'
          : 'In ${r.year - 1} you were ${last.label}.',
    if (pick.nearMiss case final near?) 'Near miss: ${near.label}.',
  ].join(' ');
  return WrapCardView(
    waits: !open,
    summary: open
        ? 'Your ${r.year} money type is ${pick.type.label}. $why $extra'
        : 'Your ${r.year} money type is hidden. Use Reveal to see it.',
    body: _column([
      const WrapText('We looked at how you move money.', size: 16),
      const SizedBox(height: 8),
      WrapText(
        'Your ${r.year} money type is…',
        size: 22,
        weight: FontWeight.w800,
      ),
      const SizedBox(height: 18),
      _Flip(
        open: open,
        onOpen: onOpen,
        back: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WrapText(
              pick.type.label,
              size: 30,
              weight: FontWeight.w900,
              color: BrandTokens.text,
              align: TextAlign.center,
            ),
            const SizedBox(height: 8),
            WrapText(
              why,
              size: 15,
              color: BrandTokens.text,
              align: TextAlign.center,
            ),
          ],
        ),
      ),
      if (open && extra.isNotEmpty) ...[
        const SizedBox(height: 14),
        WrapText(extra, size: 15),
      ],
    ]),
  );
}

String _typeWhy(MoneyType type, YearFigures f) {
  String pc(double share) => '${(share * 100).round()}%';
  final p = f.pattern;
  return switch (type) {
    MoneyType.provider =>
      '${pc(p.familyShare)} of what you spent went to family.',
    MoneyType.billPayer => '${pc(p.billShare)} of it went to paybills.',
    MoneyType.steadySaver => 'You kept ${f.keptPercent ?? 0}% of money in.',
    MoneyType.weekendSpender =>
      '${pc(p.weekendShare)} of your spending was on weekends.',
    MoneyType.cashMover => '${pc(p.cashShare)} of your money left as cash.',
    MoneyType.hustler =>
      '${pc(p.businessShare)} of your money in came from business.',
    MoneyType.planner => 'Your months looked a lot alike. Planned.',
    MoneyType.balancer => 'A bit of everything, nothing too much.',
  };
}

class _Flip extends StatelessWidget {
  const _Flip({required this.open, required this.onOpen, required this.back});

  final bool open;
  final VoidCallback onOpen;
  final Widget back;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final front = Semantics(
      button: true,
      label: 'Reveal my money type',
      excludeSemantics: true,
      child: Material(
        color: Colors.white.withValues(alpha: 0.12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: const BorderSide(color: Colors.white70, width: 2),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onOpen,
          child: const SizedBox(
            width: double.infinity,
            height: 200,
            child: Center(
              child: WrapText(
                'Tap to reveal',
                size: 20,
                weight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
    final backCard = Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 200),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
      ),
      child: back,
    );
    if (still) return open ? backCard : front;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: open ? 1 : 0),
      duration: const Duration(milliseconds: 700),
      builder: (context, t, _) {
        final showBack = t >= 0.5;
        final angle = showBack ? (1 - t) * math.pi : t * math.pi;
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.001)
            ..rotateY(angle),
          child: showBack ? backCard : front,
        );
      },
    );
  }
}

WrapCardView placesCard(YearReview r) {
  final places = r.now.places;
  final first = places.first;
  final head = first.count >= 50
      ? '${first.name} basically knows you by name.'
      : 'You kept going back to ${first.name}.';
  return WrapCardView(
    summary:
        'Your top ${places.length} spots. $head '
        '${[for (final (i, p) in places.indexed) '${i + 1}, ${p.name}: ${_plural(p.count, 'time')}, ${_kes(p.amountMinor)}'].join('. ')}.',
    body: _column([
      WrapText('Your top ${places.length} spots', size: 16),
      const SizedBox(height: 6),
      WrapText(head, size: 22, weight: FontWeight.w800),
      const SizedBox(height: 8),
      Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: BrandTokens.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [for (final (i, p) in places.indexed) _Ranked(i + 1, p)],
        ),
      ),
    ]),
  );
}

class _Ranked extends StatelessWidget {
  const _Ranked(this.rank, this.payee);

  final int rank;
  final YearPayee payee;

  @override
  Widget build(BuildContext context) {
    final initials = [
      for (final w in payee.name.split(' ').where((w) => w.isNotEmpty).take(2))
        w[0].toUpperCase(),
    ].join();
    const ink = BrandTokens.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: ink, shape: BoxShape.circle),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: WrapText('$rank', size: 14, weight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: BrandTokens.border,
              borderRadius: BorderRadius.circular(12),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: WrapText(
                initials,
                size: 15,
                weight: FontWeight.w700,
                color: ink,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WrapText(
                  payee.name,
                  size: 16,
                  weight: FontWeight.w700,
                  color: ink,
                ),
                WrapText(
                  '${_plural(payee.count, 'time')} · ${_kes(payee.amountMinor)}',
                  size: 13,
                  weight: FontWeight.w500,
                  color: BrandTokens.textMuted,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

WrapCardView personCard(YearReview r) {
  final p = r.now.people.first;
  final weeks = r.now.from.daysUntil(r.now.to) / 7;
  final line = p.count >= weeks * 0.8
      ? "That's almost once a week. They noticed."
      : p.count >= 12
      ? "That's more than once a month. Someone's lucky."
      : 'Small and steady. It adds up.';
  return WrapCardView(
    summary:
        'Your number one person is ${p.name}. '
        '${_plural(p.count, 'time')}, ${_kes(p.amountMinor)}. $line',
    body: _column([
      const WrapText('Your number one person', size: 16),
      const SizedBox(height: 16),
      WrapText(p.name, size: 56, weight: FontWeight.w900, big: true),
      _gap,
      WrapText(
        '${_plural(p.count, 'time')}. ${_kes(p.amountMinor)}.',
        size: 22,
        weight: FontWeight.w800,
      ),
      const SizedBox(height: 10),
      WrapText(line, size: 16),
    ]),
  );
}

WrapCardView rhythmCard(YearReview r) {
  final day = r.now.topWeekday!;
  final name = _weekdayNames[day - 1];
  final lastDay = r.before?.topWeekday;
  final lasted = r.now.daysLasted;
  final lastedBefore = r.before?.daysLasted;
  final pill = lastDay == null
      ? null
      : lastDay == day
      ? '${name}s had you in ${r.year - 1} too'
      : '${_weekdayNames[lastDay - 1]}s had you in ${r.year - 1}';
  final payday = lasted == null
      ? null
      : 'Payday to payday, your money lasted ${_plural(lasted, 'day')}.'
            '${lastedBefore == null ? '' : ' Last year: $lastedBefore.'}';
  return WrapCardView(
    summary:
        'Your rhythm. You spent most on ${name}s. '
        '${pill == null ? '' : '$pill. '}${payday ?? ''}',
    body: _column([
      const WrapText('Your rhythm', size: 16),
      WrapText('$name person.', size: 52, weight: FontWeight.w900, big: true),
      if (pill != null) _Pill(pill),
      const SizedBox(height: 18),
      ExcludeSemantics(
        child: _Bars(
          r.now.weekdayOutMinor,
          const ['M', 'T', 'W', 'T', 'F', 'S', 'S'],
          highlight: day - 1,
          height: 130,
        ),
      ),
      if (payday != null) ...[
        const SizedBox(height: 16),
        WrapText(payday, size: 16),
      ],
    ]),
  );
}

WrapCardView leaksCard(YearReview r) {
  final f = r.now;
  final everyday = everydayOf(f.leaksMinor);
  final change = r.leaksChangePercent;
  final compare = change == null
      ? ''
      : change <= 0
      ? " But it's down ${change.abs()}% on ${r.year - 1}."
      : " That's up $change% on ${r.year - 1}.";
  final line = "That's about ${everyday.count} ${everyday.what}.$compare";
  final rows = [
    if (f.chargesMinor > 0) ('M-Pesa and bank charges', f.chargesMinor),
    if (f.exchangeMinor > 0) ('Bank rates on exchange', f.exchangeMinor),
    if (f.fulizaFeesMinor > 0) ('Fuliza', f.fulizaFeesMinor),
  ];
  return WrapCardView(
    summary:
        'The small leaks: ${_kes(f.leaksMinor)} went to fees, charges and '
        'Fuliza. $line '
        '${[for (final (l, v) in rows) '$l ${_kes(v)}'].join(', ')}.',
    body: _column([
      const WrapText('The small leaks', size: 16),
      CountUp(f.leaksMinor, format: _kes, size: 48),
      const SizedBox(height: 8),
      const WrapText(
        'went to fees, charges and Fuliza.',
        size: 22,
        weight: FontWeight.w800,
      ),
      _gap,
      WrapText(line, size: 16),
      WrapBox(children: [for (final (l, v) in rows) WrapRow(l, _kes(v))]),
    ]),
  );
}

WrapCardView glowUpCard(YearReview r) {
  final f = r.now;
  final b = r.before;
  final run = f.longestRunStart == null
      ? null
      : 'Longest no-spend run: ${_plural(f.longestRun, 'day')} in '
            '${_monthNames[f.longestRunStart!.month - 1]}.'
            '${f.longestRun >= 5 ? ' Legendary.' : ''}';
  return WrapCardView(
    summary:
        'Your glow-up. You used Fuliza ${_plural(f.fulizaDraws, 'time')}'
        '${b == null ? '' : ', against ${b.fulizaDraws} the year before'}. '
        '${_plural(f.noSpendDays, 'no-spend day')}'
        '${b == null ? '' : ', against ${b.noSpendDays}'}. ${run ?? ''}',
    body: _column([
      const WrapText('Your glow-up', size: 16),
      _Versus(b?.fulizaDraws, f.fulizaDraws, 'times you used Fuliza'),
      _Versus(b?.noSpendDays, f.noSpendDays, 'no-spend days'),
      if (run != null) ...[
        const SizedBox(height: 18),
        WrapText(run, size: 22, weight: FontWeight.w800),
      ],
    ]),
  );
}

class _Versus extends StatelessWidget {
  const _Versus(this.before, this.now, this.label);

  final int? before;
  final int now;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              if (before != null) ...[
                Text(
                  '$before',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    decoration: TextDecoration.lineThrough,
                    decorationColor: Colors.white70,
                  ),
                ),
                const Text(
                  '  →  ',
                  style: TextStyle(color: Colors.white, fontSize: 24),
                ),
              ],
              Text(
                '$now',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 46,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
        ),
        WrapText(label, size: 15, align: TextAlign.center),
      ],
    ),
  );
}

WrapCardView businessCard(YearReview r) {
  final b = r.businesses.first;
  final hours = (b.minutes / 60).round();
  final invoiced = [
    for (final MapEntry(:key, :value) in b.invoiced.entries)
      formatMoney(Money(value, currency: key)),
  ].join(' + ');
  final change = b.profitChangePercent;
  final line = change == null
      ? (b.profitMinor > 0 ? 'In profit. Boss moves.' : 'Building. Keep going.')
      : change >= 0
      ? 'Profit up $change% on ${r.year - 1}. Boss moves.'
      : 'Profit down ${change.abs()}% on ${r.year - 1}. Next year is yours.';
  return WrapCardView(
    summary:
        'Meanwhile at ${b.name}: ${_plural(b.daysWorked, 'day')} worked, '
        '${_plural(hours, 'hour')}, ${_plural(b.clients, 'client')}. '
        '${invoiced.isEmpty ? '' : 'Invoiced $invoiced. '}'
        '${b.invoices == 0 ? '' : 'Paid on time: ${b.paidOnTime} of ${b.invoices}. '}'
        '${b.busiestProject == null ? '' : 'Busiest project: ${b.busiestProject}. '}$line',
    body: _column([
      WrapText('Meanwhile at ${b.name}', size: 16),
      CountUp(
        b.daysWorked,
        format: (v) => '$v ${v == 1 ? 'day' : 'days'}',
        size: 52,
      ),
      WrapText(
        'worked. ${_plural(hours, 'hour')}. ${_plural(b.clients, 'client')}.',
        size: 22,
        weight: FontWeight.w800,
      ),
      WrapBox(
        children: [
          if (invoiced.isNotEmpty) WrapRow('Invoiced', invoiced),
          if (b.invoices > 0)
            WrapRow('Paid on time', '${b.paidOnTime} of ${b.invoices}'),
          if (b.busiestProject case final p?)
            WrapRow(
              'Busiest project',
              '$p · ${(b.busiestMinutes / 60).round()} h',
            ),
        ],
      ),
      const SizedBox(height: 18),
      WrapText(line, size: 16),
    ]),
  );
}

/// The lines of the share card: hidden swaps names for plain words and
/// amounts for dots.
List<(String, String)> shareRows(YearReview r, {required bool hidden}) {
  final f = r.now;
  String amount(int minor) =>
      hidden ? '${BaseCurrency.code} •••••' : _kes(minor);
  final kept = f.keptPercent;
  final keptBefore = r.before?.keptPercent;
  return [
    if (kept != null)
      ('Kept', keptBefore == null ? '$kept%' : '$kept% · was $keptBefore%'),
    if (f.places.isNotEmpty)
      ('Top spot', hidden ? f.places.first.generic : f.places.first.name),
    if (f.people.isNotEmpty)
      ('Top person', hidden ? f.people.first.generic : f.people.first.name),
    if (f.topWeekday case final d?) ('Big day', '${_weekdayNames[d - 1]}s'),
    if (f.daysLasted case final days?) ('Pay lasted', _plural(days, 'day')),
    if (f.inMinor > 0) ('Brought in', amount(f.inMinor)),
    if (f.leaksMinor > 0) ('Small leaks', amount(f.leaksMinor)),
  ];
}

/// The share card's picture.
class ShareCardBox extends StatelessWidget {
  const ShareCardBox({super.key, required this.review, required this.hidden});

  final YearReview review;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final type = review.now.moneyType.type;
    final who = review.name == null || hidden ? 'My' : "${review.name}'s";
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            wrapPalette[wrapColourOf(type)].$1,
            wrapPalette[wrapColourOf(type)].$2,
          ],
        ),
        borderRadius: const BorderRadius.all(Radius.circular(22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WrapText('$who ${review.year}', size: 15),
          WrapText(type.label, size: 26, weight: FontWeight.w900),
          for (final (l, v) in shareRows(review, hidden: hidden)) WrapRow(l, v),
          const SizedBox(height: 6),
          const WrapText('Pesa Clarity', size: 13),
        ],
      ),
    );
  }
}
