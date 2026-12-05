import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../domain/wrapped/year_review.dart';
import '../../../theme/brand_tokens.dart';
import '../application/wrap_sounds.dart';
import '../application/wrapped_providers.dart';
import 'wrap_share_sheet.dart';
import 'wrapped_cards.dart';

/// "Your year" for [year], played as a story over the whole screen.
class YourYearScreen extends ConsumerWidget {
  const YourYearScreen({super.key, required this.year});

  final int year;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final review = ref.watch(yearReviewProvider(year));
    return Scaffold(
      backgroundColor: wrapPalette[2].$1,
      body: switch (review) {
        AsyncData(value: final r?) when !r.isEmpty => WrapStory(review: r),
        AsyncData() || AsyncError() => _Nothing(year: year),
        _ => const Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      },
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing({required this.year});

  final int year;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: IconButton(
              tooltip: 'Close',
              color: Colors.white,
              icon: const Icon(Icons.close),
              onPressed: () => context.pop(),
            ),
          ),
          const Spacer(),
          WrapText(
            'Nothing to look back on in $year yet.',
            size: 22,
            weight: FontWeight.w800,
          ),
          const Spacer(),
        ],
      ),
    ),
  );
}

/// The story player: progress bars, tap right to go on and left to go
/// back, hold to pause. Cards move on by themselves unless motion is
/// reduced or a screen reader is on; a quiz or a flip waits for the person.
class WrapStory extends ConsumerStatefulWidget {
  const WrapStory({
    super.key,
    required this.review,
    this.start = WrapCard.intro,
    this.revealed = false,
  });

  final YearReview review;

  /// The card to start on, for screenshots.
  final WrapCard start;

  /// Starts with the quiz answered and the money type turned over.
  final bool revealed;

  @override
  ConsumerState<WrapStory> createState() => _WrapStoryState();
}

class _WrapStoryState extends ConsumerState<WrapStory>
    with TickerProviderStateMixin {
  static const _cardTime = Duration(seconds: 7);

  late final AnimationController _progress = AnimationController(
    vsync: this,
    duration: _cardTime,
  )..addStatusListener(_onDone);
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 7),
  );
  late final AnimationController _confetti = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  Timer? _ticks;

  late var _index = math.max(0, _cards.indexOf(widget.start));
  var _paused = false;
  late int? _answer = widget.revealed ? widget.review.now.topMonth : null;
  late var _open = widget.revealed;

  List<WrapCard> get _cards => widget.review.cards;

  bool get _still =>
      ref.read(wrapStillProvider) ||
      MediaQuery.disableAnimationsOf(context) ||
      MediaQuery.accessibleNavigationOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _restart();
  }

  /// Plays [sound] when the person turned sounds on, and not while the
  /// story keeps still: less motion means a quieter story too.
  void _play(WrapSound sound) {
    if (_still || ref.read(wrapSoundOnProvider).value != true) return;
    unawaited(ref.read(wrapSoundPlayerProvider).play(sound));
  }

  @override
  void dispose() {
    _ticks?.cancel();
    _progress.dispose();
    _float.dispose();
    _confetti.dispose();
    super.dispose();
  }

  void _onDone(AnimationStatus status) {
    if (status == AnimationStatus.completed) _go(1);
  }

  bool get _waits => _view(_cards[_index]).waits;

  void _restart() {
    _progress.stop();
    _progress.value = 0;
    _ticks?.cancel();
    if (_still) {
      _float.stop();
      return;
    }
    if (!_float.isAnimating) _float.repeat(reverse: true);
    final last = _cards[_index] == WrapCard.share;
    if (last) {
      _confetti.forward(from: 0);
      _play(WrapSound.pop);
    }
    if (_counts(_cards[_index])) {
      // A few ticks while the number counts up.
      var left = 5;
      _ticks = Timer.periodic(const Duration(milliseconds: 240), (t) {
        if (--left <= 0) t.cancel();
        _play(WrapSound.tick);
      });
    }
    if (!_paused && !_waits && !last) _progress.forward();
  }

  void _go(int by) {
    final next = _index + by;
    if (next < 0 || next >= _cards.length) return;
    if (by > 0 && _waits) return;
    setState(() => _index = next);
    _restart();
  }

  void _pause(bool paused) {
    setState(() => _paused = paused);
    if (paused) {
      _progress.stop();
    } else if (!_still && !_waits && _cards[_index] != WrapCard.share) {
      _progress.forward();
    }
  }

  bool _counts(WrapCard card) =>
      card == WrapCard.moneyIn ||
      card == WrapCard.leaks ||
      card == WrapCard.business;

  void _answered(int month) {
    _play(WrapSound.reveal);
    setState(() => _answer = month);
    _restart();
  }

  void _flipped() {
    _play(WrapSound.reveal);
    setState(() => _open = true);
    _restart();
  }

  WrapCardView _view(WrapCard card) {
    final r = widget.review;
    return switch (card) {
      WrapCard.intro => introCard(r),
      WrapCard.quiz => quizCard(r, answer: _answer, onAnswer: _answered),
      WrapCard.moneyIn => moneyInCard(r),
      WrapCard.moneyType => moneyTypeCard(r, open: _open, onOpen: _flipped),
      WrapCard.places => placesCard(r),
      WrapCard.person => personCard(r),
      WrapCard.rhythm => rhythmCard(r),
      WrapCard.leaks => leaksCard(r),
      WrapCard.glowUp => glowUpCard(r),
      WrapCard.business => businessCard(r),
      WrapCard.share => _shareView(r),
    };
  }

  WrapCardView _shareView(YearReview r) {
    final title = yearTitle(r);
    return WrapCardView(
      summary:
          'Your share card. Amounts and names are hidden. '
          '${[for (final (l, v) in shareRows(r, hidden: true)) '$l: $v'].join('. ')}',
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WrapText(title, size: 16),
          const SizedBox(height: 8),
          ExcludeSemantics(child: ShareCardBox(review: r, hidden: true)),
          const SizedBox(height: 16),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: BrandTokens.text,
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: () => showWrapShareSheet(context, r),
            child: WrapText(
              'Share my ${r.year}',
              size: 16,
              weight: FontWeight.w800,
              color: BrandTokens.text,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = _cards[_index];
    final view = _view(card);
    final colours =
        wrapPalette[(wrapColourOf(widget.review.now.moneyType.type) + _index) %
            wrapPalette.length];
    final title = yearTitle(widget.review);
    final still = _still;
    final width = MediaQuery.sizeOf(context).width;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _go(d.localPosition.dx < width * 0.3 ? -1 : 1),
      onLongPressStart: (_) => _pause(true),
      onLongPressEnd: (_) => _pause(false),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colours.$1, colours.$2],
          ),
        ),
        child: Stack(
          children: [
            if (!still) _Blobs(animation: _float, seed: _index),
            SafeArea(
              // On tablets, foldables and in landscape the story keeps a
              // phone's width, centred.
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: Column(
                    children: [
                      _Top(
                        title: title,
                        count: _cards.length,
                        index: _index,
                        progress: _progress,
                        paused: _paused,
                        onPause: still ? null : () => _pause(!_paused),
                        sound: ref.watch(wrapSoundOnProvider).value ?? false,
                        onSound: (on) =>
                            ref.read(wrapSoundOnProvider.notifier).set(on),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          key: ValueKey(card),
                          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                          child: Semantics(
                            container: true,
                            liveRegion: true,
                            label: view.summary,
                            child:
                                card == WrapCard.quiz ||
                                    card == WrapCard.moneyType ||
                                    card == WrapCard.share
                                ? view.body
                                : ExcludeSemantics(child: view.body),
                          ),
                        ),
                      ),
                      _Steps(
                        canBack: _index > 0,
                        canNext: _index < _cards.length - 1 && !view.waits,
                        onBack: () => _go(-1),
                        onNext: () => _go(1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!still && card == WrapCard.share)
              IgnorePointer(child: _Confetti(animation: _confetti)),
          ],
        ),
      ),
    );
  }
}

class _Top extends StatelessWidget {
  const _Top({
    required this.title,
    required this.count,
    required this.index,
    required this.progress,
    required this.paused,
    required this.onPause,
    required this.sound,
    required this.onSound,
  });

  final String title;
  final int count;
  final int index;
  final Animation<double> progress;
  final bool paused;
  final VoidCallback? onPause;
  final bool sound;
  final ValueChanged<bool> onSound;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 8, 4, 0),
    child: Column(
      children: [
        ExcludeSemantics(
          child: AnimatedBuilder(
            animation: progress,
            builder: (context, _) => Row(
              children: [
                for (var i = 0; i < count; i++)
                  Expanded(
                    child: Container(
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: Colors.white38,
                        borderRadius: BorderRadius.circular(2),
                      ),
                      alignment: AlignmentDirectional.centerStart,
                      child: FractionallySizedBox(
                        widthFactor: i < index
                            ? 1
                            : i == index
                            ? progress.value
                            : 0,
                        child: Container(color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                label: '$title, card ${index + 1} of $count',
                excludeSemantics: true,
                child: WrapText('$title · Pesa Clarity', size: 13),
              ),
            ),
            if (onPause != null)
              IconButton(
                tooltip: paused ? 'Play' : 'Pause',
                color: Colors.white,
                icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                onPressed: onPause,
              ),
            IconButton(
              key: const Key('wrap-sound'),
              tooltip: sound ? 'Turn sound off' : 'Turn sound on',
              color: Colors.white,
              isSelected: sound,
              icon: Icon(sound ? Icons.volume_up : Icons.volume_off),
              onPressed: () => onSound(!sound),
            ),
            IconButton(
              tooltip: 'Close',
              color: Colors.white,
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ],
        ),
      ],
    ),
  );
}

class _Steps extends StatelessWidget {
  const _Steps({
    required this.canBack,
    required this.canNext,
    required this.onBack,
    required this.onNext,
  });

  final bool canBack;
  final bool canNext;
  final VoidCallback onBack;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final style = TextButton.styleFrom(
      foregroundColor: Colors.white,
      minimumSize: const Size(64, 48),
      textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Row(
        children: [
          if (canBack)
            TextButton(
              style: style,
              onPressed: onBack,
              child: const WrapText('Back', size: 15, weight: FontWeight.w700),
            )
          else
            const SizedBox(height: 48),
          const Spacer(),
          if (canNext)
            TextButton(
              style: style,
              onPressed: onNext,
              child: const WrapText('Next', size: 15, weight: FontWeight.w700),
            )
          else
            const SizedBox(height: 48),
        ],
      ),
    );
  }
}

/// Soft shapes drifting behind a card.
class _Blobs extends StatelessWidget {
  const _Blobs({required this.animation, required this.seed});

  final Animation<double> animation;
  final int seed;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(animation.value);
        final size = MediaQuery.sizeOf(context);
        Widget blob(double x, double y, double d) => Positioned(
          left: x + 30 * t,
          top: y - 40 * t,
          child: Transform.scale(
            scale: 1 + 0.15 * t,
            child: Container(
              width: d,
              height: d,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black.withValues(alpha: 0.14),
              ),
            ),
          ),
        );
        final flip = seed.isEven;
        return Stack(
          children: [
            blob(flip ? size.width - 160 : -80, flip ? -40 : 80, 260),
            blob(flip ? -70 : size.width - 140, size.height - 300, 200),
          ],
        );
      },
    ),
  );
}

class _Confetti extends StatelessWidget {
  const _Confetti({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: AnimatedBuilder(
      animation: animation,
      builder: (context, _) => CustomPaint(
        size: Size.infinite,
        painter: _ConfettiPainter(animation.value),
      ),
    ),
  );
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter(this.t);

  final double t;
  static const _colors = [
    Colors.white,
    BrandTokens.brand,
    Color(0xFF0A7A52),
    BrandTokens.warning,
    BrandTokens.brandSoft,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (t <= 0 || t >= 1) return;
    final random = math.Random(7);
    final paint = Paint();
    for (var i = 0; i < 60; i++) {
      final x = random.nextDouble() * size.width;
      final delay = random.nextDouble() * 0.3;
      final p = ((t - delay) / (1 - delay)).clamp(0.0, 1.0);
      final y = -20 + p * p * (size.height + 40);
      paint.color = _colors[i % _colors.length];
      canvas
        ..save()
        ..translate(x, y)
        ..rotate(random.nextDouble() * math.pi + p * 6)
        ..drawRect(const Rect.fromLTWH(-4, -7, 8, 14), paint)
        ..restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter old) => old.t != t;
}
