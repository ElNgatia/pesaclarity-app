import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../data/mappers/review_mappers.dart';
import '../../../data/repositories/app_settings_repository.dart';
import '../../../data/repositories/review_inbox_repository.dart';
import '../../../domain/review/review_item_info.dart';
import '../../../domain/time/calendar.dart';

/// How many items waiting brings the "Start from a recent date?" card.
const startFromAfter = 50;

/// Where sorting starts: items before the day are left as they are. They
/// stay in totals and Activity and can be sorted any time; older messages
/// to check are set aside, never deleted. Null: everything is asked about.
class SortFrom {
  const SortFrom({this.day, this.broughtBack = const {}});

  final CalendarDate? day;

  /// Messages before [day] brought back to check one by one.
  final Set<int> broughtBack;

  /// Whether something on [date] is asked about.
  bool asks(CalendarDate date) => day == null || !date.isBefore(day!);

  /// Whether message [item] waits to be checked.
  bool asksMessage(ReviewItemInfo item) =>
      asks(CalendarDate.local(item.receivedAt)) ||
      broughtBack.contains(item.id);
}

class SortFromController extends AsyncNotifier<SortFrom> {
  static const settingsKey = 'review.sortFrom';

  @override
  Future<SortFrom> build() async {
    final json = await ref
        .watch(appSettingsRepositoryProvider)
        .readJson(settingsKey);
    final day = json?['day'];
    final back = json?['broughtBack'];
    return SortFrom(
      day: day is String ? _parse(day) : null,
      broughtBack: {
        if (back is List)
          for (final id in back)
            if (id is int) id,
      },
    );
  }

  static CalendarDate? _parse(String text) {
    final p = text.split('-').map(int.tryParse).toList();
    if (p.length != 3 || p.contains(null)) return null;
    return CalendarDate(p[0]!, p[1]!, p[2]!);
  }

  Future<void> _save(SortFrom next) async {
    final day = next.day;
    await ref.read(appSettingsRepositoryProvider).writeJson(settingsKey, {
      if (day != null) 'day': '${day.year}-${day.month}-${day.day}',
      'broughtBack': next.broughtBack.toList()..sort(),
    });
    state = AsyncData(next);
  }

  /// Starts sorting from [day]; null asks about everything again.
  Future<void> startFrom(CalendarDate? day) => _save(SortFrom(day: day));

  /// Brings set-aside message [id] back to check.
  Future<void> bringBack(int id) async {
    final now = state.value ?? await future;
    await _save(SortFrom(day: now.day, broughtBack: {...now.broughtBack, id}));
  }
}

final sortFromProvider = AsyncNotifierProvider<SortFromController, SortFrom>(
  SortFromController.new,
);

/// Every message waiting to be checked, before any start date, oldest
/// first: for the counts the sheet shows.
final allWaitingMessagesProvider = StreamProvider<List<ReviewItemInfo>>(
  (ref) => ref
      .watch(reviewInboxRepositoryProvider)
      .watchPending()
      .map((items) => [for (final i in items) i.toInfo()]),
);

/// A message waiting to be checked, as the sorting screens list it.
typedef WaitingMessage = ({
  int id,
  String sender,
  CalendarDate day,
  bool setAside,
});

/// Every message waiting, each with whether the start date sets it aside.
final waitingMessagesProvider = Provider<List<WaitingMessage>>((ref) {
  final from = ref.watch(sortFromProvider).value ?? const SortFrom();
  return [
    for (final m
        in ref.watch(allWaitingMessagesProvider).value ??
            const <ReviewItemInfo>[])
      (
        id: m.id,
        sender: m.sender,
        day: CalendarDate.local(m.receivedAt),
        setAside: !from.asksMessage(m),
      ),
  ];
});
