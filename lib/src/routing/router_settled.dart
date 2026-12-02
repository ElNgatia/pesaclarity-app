import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'app_routes.dart';

/// Waits until [router] has left the launch screen (and the space
/// question) for the screen the person stays on, and that screen is built.
/// A sheet shown over the launch screen goes with it when the app moves on
/// to Home.
Future<void> routerSettled(GoRouter router) async {
  bool passing() => const {
    AppRoutes.launch,
    AppRoutes.chooseSpace,
  }.contains(router.routerDelegate.currentConfiguration.uri.path);
  if (passing()) {
    final left = Completer<void>();
    void check() {
      if (!passing() && !left.isCompleted) left.complete();
    }

    router.routerDelegate.addListener(check);
    try {
      await left.future;
    } finally {
      router.routerDelegate.removeListener(check);
    }
  }
  // The new screen is built before the sheet goes over it.
  await WidgetsBinding.instance.endOfFrame;
}
