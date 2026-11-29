import 'dart:async';

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import 'app_shell.dart';

/// The `extra` a screen over the tabs is opened with when back returns to
/// it after one of its links jumped into a tab: Ask then shows the
/// conversation as it was rather than starting a new one.
final class ReopenedByBack {
  const ReopenedByBack();
}

/// What the phone's back button does on the tabs once the open tab has
/// nothing left to close. A pushed screen, a sheet or a dialog closes
/// first, as always; then, the usual Android pattern:
///
/// * after a jump from one place to another, such as a figure on Home
///   opening Activity or a link under an Ask answer opening its tab, back
///   undoes the jump and returns to where the person came from;
/// * on any other tab it goes to Home;
/// * only on Home does it leave the app.
///
/// A jump is any move to another tab, or out of a screen over the tabs
/// into one, other than a tab tap, a step back or a change of space.
/// Tapping a tab starts afresh.
class TabBack {
  TabBack(this._router) {
    _last = _place();
    _seen = _router.routeInformationProvider.value;
    _router.routerDelegate.addListener(_changed);
  }

  final GoRouter _router;

  /// Where each jump came from, the latest last.
  final _jumps = <_Place>[];

  /// What showed after the last change; null until the next one after a
  /// change of space.
  _Place? _last;

  /// The route information behind the last change, which tells a step back
  /// from a move: see [_navigated].
  Object? _seen;

  /// The branch a tab tap or back itself is moving to, so the move does
  /// not count as a jump.
  int? _expected;

  static final _home = ShellBranch.home.index;

  /// Whether back has something to do on [branch]'s tab; when it has not,
  /// back leaves the app.
  bool handles(int branch) => _jumps.isNotEmpty || branch != _home;

  /// Back on [shell]'s open tab, which has nothing left to close.
  void back(StatefulNavigationShell shell) {
    final current = shell.currentIndex;
    while (_jumps.isNotEmpty) {
      final from = _jumps.removeLast();
      // One that would show the same again is skipped.
      if (from.branch == current && from.over == null) continue;
      _goBranch(shell, from.branch);
      if (from.over case final over?) {
        unawaited(_router.push<void>(over, extra: const ReopenedByBack()));
      }
      return;
    }
    if (current != _home) {
      _goBranch(shell, _home);
    } else {
      unawaited(SystemNavigator.pop());
    }
  }

  /// The person tapped [branch]'s tab while on [current]'s.
  void tabTapped(int branch, {required int current}) {
    _jumps.clear();
    _expected = branch == current ? null : branch;
  }

  /// Another space opened: back starts afresh, and the move to its Home is
  /// no jump.
  void forget() {
    _jumps.clear();
    _expected = null;
    _last = null;
  }

  void dispose() => _router.routerDelegate.removeListener(_changed);

  void _goBranch(StatefulNavigationShell shell, int branch) {
    if (branch == shell.currentIndex) return;
    _expected = branch;
    shell.goBranch(branch);
  }

  void _changed() {
    final navigated = _navigated();
    final now = _place();
    final last = _last;
    _last = now;
    if (now == null || last == null) return;
    final left = now.branch != last.branch;
    final closed = last.over != null && now.over == null;
    if (!left && !closed) return;
    final expected = _expected;
    _expected = null;
    if (left && now.branch == expected) return;
    final latest = _jumps.lastOrNull;
    if (left &&
        now.over == null &&
        latest?.over == null &&
        latest?.branch == now.branch) {
      // Back on the tab the last jump came from, by a step back off a
      // screen it opened there or by a link: that jump is done with.
      _jumps.removeLast();
      return;
    }
    if (!navigated) return;
    if (last.over case final over?) {
      // Only the latest jump from a screen over the tabs opens it again as
      // it was; an earlier one returns to the tab under it.
      final screen = Uri.parse(over).pathSegments.firstOrNull;
      for (final (i, jump) in _jumps.indexed) {
        final earlier = jump.over;
        if (earlier != null &&
            Uri.parse(earlier).pathSegments.firstOrNull == screen) {
          _jumps[i] = (branch: jump.branch, over: null);
        }
      }
    }
    _jumps.add(last);
  }

  /// Whether the change that just happened was a move (go, push or a tab)
  /// rather than a step back. A move hands the router new route
  /// information before what shows changes; a step back changes what shows
  /// first and reports it afterwards.
  bool _navigated() {
    final info = _router.routeInformationProvider.value;
    final navigated =
        !identical(info, _seen) && info.state is RouteInformationState;
    _seen = info;
    return navigated;
  }

  /// The branch showing, and the location of a screen over the tabs, such
  /// as Ask, if one is open; null while the tabs are not open.
  _Place? _place() {
    final matches = _router.routerDelegate.currentConfiguration.matches;
    for (final match in matches) {
      if (match case ShellRouteMatch(route: final StatefulShellRoute shell)) {
        final branch = shell.branches.indexWhere(
          (b) => b.navigatorKey == match.navigatorKey,
        );
        if (branch < 0) return null;
        return (
          branch: branch,
          over: identical(match, matches.last)
              ? null
              : _router.state.uri.toString(),
        );
      }
    }
    return null;
  }
}

/// A tab's branch, and the screen open over the tabs, if any.
typedef _Place = ({int branch, String? over});
