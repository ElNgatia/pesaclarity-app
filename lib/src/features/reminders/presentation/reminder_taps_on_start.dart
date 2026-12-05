import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../domain/reminders/reminder_payload.dart';
import '../../../domain/reminders/reminder_schedule.dart';
import '../../../routing/app_router.dart';
import '../../../routing/app_routes.dart';
import '../../../routing/router_settled.dart';
import '../../plan/presentation/bills_calendar_view.dart';
import '../application/reminder_taps.dart';

/// The screen a tapped reminder of [kind] opens.
String reminderRoute(ReminderKind kind) => switch (kind) {
  ReminderKind.bill || ReminderKind.budget => AppRoutes.plan,
  ReminderKind.payday => AppRoutes.payday,
  ReminderKind.collect => AppRoutes.people,
  ReminderKind.tax => AppRoutes.tax,
  ReminderKind.retainerInvoice => AppRoutes.invoices,
  ReminderKind.weeklyCheckIn => AppRoutes.insights,
  ReminderKind.cardCharge => AppRoutes.subscriptions,
  ReminderKind.safeToSpend ||
  ReminderKind.dailyAmount ||
  ReminderKind.dailyAmountMilestone => AppRoutes.home,
};

/// Opens what a tapped reminder is about: on the tap that starts the app
/// once it is unlocked and onboarded, and on each tap while it runs. A
/// bill's reminder opens Plan with that bill's sheet.
class ReminderTapsOnStart extends ConsumerStatefulWidget {
  const ReminderTapsOnStart({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ReminderTapsOnStart> createState() =>
      _ReminderTapsOnStartState();
}

class _ReminderTapsOnStartState extends ConsumerState<ReminderTapsOnStart> {
  StreamSubscription<ReminderTap>? _taps;
  bool _open = false;

  /// A tap that came before the app was ready, opened once it is.
  ReminderTap? _waiting;

  @override
  void initState() {
    super.initState();
    final taps = ref.read(reminderTapsProvider);
    _taps = taps.taps.listen(_tapped, onError: (Object _) {});
    unawaited(
      taps.launch().then<void>((tap) {
        if (tap != null) _tapped(tap);
      }, onError: (Object _) {}),
    );
    ref.listenManual(launchGateProvider, (_, gate) {
      if (!(gate.value ?? false) || _open) return;
      _open = true;
      final tap = _waiting;
      _waiting = null;
      if (tap != null) unawaited(_go(tap));
    }, fireImmediately: true);
  }

  void _tapped(ReminderTap tap) {
    if (!mounted) return;
    if (_open) {
      unawaited(_go(tap));
    } else {
      _waiting = tap;
    }
  }

  Future<void> _go(ReminderTap tap) async {
    final router = ref.read(appRouterProvider);
    await routerSettled(router);
    if (!mounted) return;
    router.go(reminderRoute(tap.kind));
    final bill = tap.bill;
    if (bill == null) return;
    await WidgetsBinding.instance.endOfFrame;
    final context = router.routerDelegate.navigatorKey.currentContext;
    if (context == null || !context.mounted) return;
    await openPlanBill(context, name: bill.name, due: bill.due);
  }

  @override
  void dispose() {
    unawaited(_taps?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
