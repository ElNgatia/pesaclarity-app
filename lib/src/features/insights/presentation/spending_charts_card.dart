import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/time/clock.dart';
import '../../../domain/insights/insights_summary.dart';
import '../../../domain/insights/spending_charts.dart';
import '../../../domain/ledger/activity_feed.dart';
import '../../../domain/time/calendar.dart';
import '../../../routing/app_routes.dart';
import '../../../shared/widgets/amounts_hidden.dart';
import '../../../shared/widgets/beside_or_under.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/layout.dart';
import '../../../theme/pesa_colors.dart';
import '../application/insights_providers.dart';
import '../application/month_labels.dart';

String _amount(BuildContext context, int minor) =>
    shownMoney(context, minor, withCurrency: false);

/// Colours for chart series, from the theme, told apart by lightness as well
/// as hue. The last is for "Other".
List<Color> chartSeries(BuildContext context) {
  final colors = PesaColors.of(context);
  return [
    colors.link,
    colors.warning,
    colors.success,
    colors.secondSeries,
    colors.textMuted,
    colors.border,
  ];
}

/// Activity for the spending behind [key] in [window], up to [today].
ActivityFilter sliceFilter(
  SliceKey key,
  ChartWindow window,
  CalendarDate today, {
  bool moneyIn = false,
}) {
  final last = window.end.addDays(-1);
  final range = ActivityFilter(
    from: window.start,
    to: today.isBefore(last) ? today : last,
  );
  return switch (key) {
    CategorySlice(:final categoryId) => range.copyWith(
      categoryId: () => categoryId,
    ),
    UncategorisedSlice() => range.copyWith(uncategorised: true),
    FeesSlice() => range.copyWith(type: ActivityType.fees),
    OtherSlice() => range.copyWith(
      type: moneyIn ? ActivityType.moneyIn : ActivityType.spending,
    ),
  };
}

/// Insights: the period switch, spending by category as a ring, spending so
/// far against the period before as two lines and, for the year, spending
/// month by month. Tapping a category or a month opens its transactions.
class SpendingChartsSection extends ConsumerWidget {
  const SpendingChartsSection({this.trend = const [], super.key});

  /// Recent months, oldest first, shown under the year.
  final List<MonthInsight> trend;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(insightsFilterProvider);
    final chart = ref.watch(spendingChartProvider).value;
    final names = ref.watch(categoryNamesProvider).value ?? const {};
    final subcategories = ref.watch(subcategoriesProvider).value ?? const {};
    final today = CalendarDate.local(ref.watch(clockProvider)());
    final names2 = timeNames(filter.time, today);
    final window = ref.watch(insightsWindowProvider).now;
    // Spending month by month, for a time longer than a month.
    final showTrend = !filter.moneyIn && window.days > 62 && trend.isNotEmpty;
    void open(ActivityFilter filter) =>
        context.go(AppRoutes.activityWith(filter));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chart == null)
          const SizedBox(
            height: 160,
            child: Center(child: CircularProgressIndicator.adaptive()),
          )
        else ...[
          _BreakdownCard(
            chart: chart,
            names: names,
            time: names2,
            moneyIn: filter.moneyIn,
            onOpen: (key) => switch (key) {
              // A category with subcategories opens its breakdown; the
              // ring keeps it as one slice.
              CategorySlice(:final categoryId)
                  when subcategories.containsKey(categoryId) =>
                context.go(AppRoutes.categoryBreakdown(categoryId)),
              _ => open(
                sliceFilter(key, chart.window, today, moneyIn: filter.moneyIn),
              ),
            },
          ),
          const SizedBox(height: 12),
          _SoFarCard(chart: chart, time: names2, moneyIn: filter.moneyIn),
          if (showTrend) ...[
            const SizedBox(height: 12),
            MonthlyTrendCard(
              trend,
              onOpen: (month) => open(
                ActivityFilter(
                  from: month.firstDay,
                  to: today.isBefore(month.lastDay) ? today : month.lastDay,
                  type: ActivityType.spending,
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

String sliceLabel(SliceKey key, Map<int, String> names) => switch (key) {
  CategorySlice(:final categoryId) => names[categoryId] ?? 'Category',
  FeesSlice() => 'Fees',
  UncategorisedSlice() => 'Uncategorised',
  OtherSlice() => 'Other',
};

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.chart,
    required this.names,
    required this.time,
    required this.moneyIn,
    required this.onOpen,
  });

  final SpendingChart chart;
  final Map<int, String> names;
  final TimeNames time;
  final bool moneyIn;
  final void Function(SliceKey key) onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final series = chartSeries(context);
    Color colorOf(int i, SliceKey key) =>
        key is OtherSlice ? series.last : series[i % (series.length - 1)];

    if (chart.slices.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(Layout.cardPadding),
          child: Text(
            '${moneyIn ? 'Money in' : 'Spending'} for '
            '${time.current.toLowerCase()} shows here as it comes in.',
            style: theme.textTheme.bodyMedium!.copyWith(
              color: colors.textMuted,
            ),
          ),
        ),
      );
    }

    final description = [
      for (final s in chart.slices)
        '${sliceLabel(s.key, names)} ${_amount(context, s.amountMinor)}',
    ].join(', ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Semantics(
              label: 'Spending by category: $description',
              excludeSemantics: true,
              child: SizedBox.square(
                dimension: 128,
                child: CustomPaint(
                  painter: _RingPainter(
                    fractions: [for (final s in chart.slices) chart.shareOf(s)],
                    colors: [
                      for (final (i, s) in chart.slices.indexed)
                        colorOf(i, s.key),
                    ],
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          moneyIn ? 'Money in' : 'Spent',
                          style: theme.textTheme.labelSmall!.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              _amount(context, chart.totalMinor),
                              style: AppTypography.tileFigure(
                                theme.colorScheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                children: [
                  for (final (i, s) in chart.slices.indexed)
                    InkWell(
                      key: Key('slice-$i'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => onOpen(s.key),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Row(
                          children: [
                            Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: colorOf(i, s.key),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              // Long names get a second line before they
                              // shorten; the amount moves under the name
                              // where it would otherwise break a word.
                              child: BesideOrUnder(
                                lead: Text(
                                  sliceLabel(s.key, names),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall,
                                ),
                                end: Text(
                                  _amount(context, s.amountMinor),
                                  style: theme.textTheme.bodySmall!.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right,
                              size: 16,
                              color: colors.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fractions, required this.colors});

  final List<double> fractions;
  final List<Color> colors;

  static const _stroke = 16.0;
  static const _gap = 0.03;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - _stroke / 2,
    );
    final gap = fractions.length > 1 ? _gap : 0.0;
    var start = -math.pi / 2;
    for (final (i, fraction) in fractions.indexed) {
      final sweep = fraction * 2 * math.pi;
      canvas.drawArc(
        rect,
        start + gap / 2,
        math.max(sweep - gap, 0.001),
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke
          ..color = colors[i],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fractions != fractions || old.colors != colors;
}

class _SoFarCard extends StatelessWidget {
  const _SoFarCard({
    required this.chart,
    required this.time,
    required this.moneyIn,
  });

  final SpendingChart chart;
  final TimeNames time;
  final bool moneyIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final before = time.previous;
    final change = chart.changeToDateMinor;
    // Less money in is the one to watch; less spending is good.
    final good = moneyIn ? colors.warning : colors.successText;
    final bad = moneyIn ? colors.successText : colors.warning;
    final (changeText, changeColor) = switch (change) {
      null => (null, null),
      0 => ('Same as $before', colors.textMuted),
      < 0 => ('${_amount(context, -change)} under $before', good),
      _ => ('${_amount(context, change)} over $before', bad),
    };
    final what = moneyIn ? 'Money in' : 'Spending';

    final ongoing = chart.cumulative.length < chart.window.days;
    final title = Text(
      ongoing ? '${time.current} so far' : time.current,
      style: theme.textTheme.titleSmall,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (changeText == null)
              title
            else
              BesideOrUnder(
                lead: title,
                end: Text(
                  changeText,
                  key: const Key('chart-change'),
                  style: theme.textTheme.labelMedium!.copyWith(
                    color: changeColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Semantics(
              label:
                  '$what so far, ${time.current.toLowerCase()}: '
                  '${_amount(context, chart.cumulative.lastOrNull ?? 0)}. '
                  '${_capital(before)} in all: '
                  '${_amount(context, chart.previousCumulative.lastOrNull ?? 0)}.',
              excludeSemantics: true,
              child: SizedBox(
                height: 120,
                child: CustomPaint(
                  size: Size.infinite,
                  painter: _LinesPainter(
                    current: chart.cumulative,
                    previous: chart.previousCumulative,
                    days: math.max(
                      chart.window.days,
                      chart.previousCumulative.length,
                    ),
                    currentColor: PesaColors.of(context).link,
                    previousColor: colors.textMuted,
                    gridColor: colors.border,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Wraps onto two lines when large text makes both too wide.
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                _Key(color: PesaColors.of(context).link, label: time.current),
                _Key(
                  color: colors.textMuted,
                  label: _capital(before),
                  dashed: true,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.label, this.dashed = false});

  final Color color;
  final String label;
  final bool dashed;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: dashed ? 2 : 3,
        color: dashed ? color.withValues(alpha: .6) : color,
      ),
      const SizedBox(width: 6),
      Text(label, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class _LinesPainter extends CustomPainter {
  _LinesPainter({
    required this.current,
    required this.previous,
    required this.days,
    required this.currentColor,
    required this.previousColor,
    required this.gridColor,
  });

  final List<int> current;
  final List<int> previous;
  final int days;
  final Color currentColor;
  final Color previousColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final y in [0.0, size.height / 2, size.height]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final top = [...current, ...previous].fold(0, math.max);
    if (top <= 0 || days < 2) return;

    Offset point(int day, int total) => Offset(
      size.width * day / (days - 1),
      size.height - size.height * total / top,
    );
    Path pathOf(List<int> totals) {
      final path = Path();
      for (final (day, total) in totals.indexed) {
        final p = point(day, total);
        day == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      return path;
    }

    final previousPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = previousColor.withValues(alpha: .6);
    for (final metric in pathOf(previous).computeMetrics()) {
      for (var d = 0.0; d < metric.length; d += 8) {
        canvas.drawPath(metric.extractPath(d, d + 4), previousPaint);
      }
    }

    canvas.drawPath(
      pathOf(current),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = currentColor,
    );
    if (current.isNotEmpty) {
      canvas.drawCircle(
        point(current.length - 1, current.last),
        5,
        Paint()..color = currentColor,
      );
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) =>
      old.current != current ||
      old.previous != previous ||
      old.currentColor != currentColor;
}

/// Spending month by month, the latest month highlighted. Tapping a month
/// opens its spending.
class MonthlyTrendCard extends StatelessWidget {
  const MonthlyTrendCard(this.trend, {required this.onOpen, super.key});

  final List<MonthInsight> trend;
  final void Function(YearMonth month) onOpen;

  static const _chartHeight = 100.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = PesaColors.of(context);
    final largest = trend.fold(
      0,
      (m, x) => x.spendingMinor > m ? x.spendingMinor : m,
    );
    double fraction(int value) =>
        value <= 0 || largest <= 0 ? 0 : value / largest;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Spending, last ${trend.length} months',
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final (i, m) in trend.indexed)
                  Expanded(
                    child: Semantics(
                      button: true,
                      label:
                          '${monthName(m.month)} ${_amount(context, m.spendingMinor)}',
                      excludeSemantics: true,
                      child: InkWell(
                        key: Key('trend-$i'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onOpen(m.month),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Column(
                            children: [
                              Container(
                                height:
                                    8 +
                                    (_chartHeight - 8) *
                                        fraction(m.spendingMinor),
                                decoration: BoxDecoration(
                                  color: i == trend.length - 1
                                      ? PesaColors.of(context).link
                                      : colors.border,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                shortMonthName(m.month),
                                style: theme.textTheme.labelMedium!.copyWith(
                                  color: i == trend.length - 1
                                      ? theme.colorScheme.onSurface
                                      : colors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _capital(String text) =>
    text.isEmpty ? text : text[0].toUpperCase() + text.substring(1);
