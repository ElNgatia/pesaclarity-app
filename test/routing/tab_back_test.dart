// What the phone's back button does on the tabs: it undoes a jump from one
// screen to another, returning to where the person came from; on any other
// tab it goes to Home; only on Home does it leave the app. A pushed screen
// or a sheet still closes first, Android's predictive back still knows when
// back leaves the app, and iPhone's edge swipe is as it was.
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pesaclarity/src/app.dart';
import 'package:pesaclarity/src/core/time/clock.dart';
import 'package:pesaclarity/src/data/database/app_database.dart';
import 'package:pesaclarity/src/data/repositories/onboarding_repository.dart';
import 'package:pesaclarity/src/domain/spaces/space.dart';
import 'package:pesaclarity/src/features/ask/application/ask_providers.dart';
import 'package:pesaclarity/src/features/ask/model/ask_model_controller.dart';
import 'package:pesaclarity/src/features/payees/presentation/transaction_sheet.dart';
import 'package:pesaclarity/src/features/spaces/application/spaces_providers.dart';
import 'package:pesaclarity/src/routing/app_router.dart';
import 'package:pesaclarity/src/routing/app_routes.dart';
import 'package:pesaclarity/src/routing/app_shell.dart';

import '../domain/fixtures.dart';
import '../helpers/test_app.dart';
import '../screenshots/personal_records.dart';

/// What the app told the phone: how often to close, and whether it handles
/// back itself, which keeps Android's predictive back from closing it.
class _Phone {
  _Phone(this.db);

  final AppDatabase db;
  var exits = 0;
  final handlesBack = <bool>[];
}

/// The made-up salaried person's records, at Home, with money in from a
/// number not named yet.
Future<_Phone> _start(WidgetTester tester) async {
  final phone = _Phone(openTestDatabase());
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      switch (call.method) {
        case 'SystemNavigator.pop':
          phone.exits++;
        case 'SystemNavigator.setFrameworkHandlesBack':
          phone.handlesBack.add(call.arguments! as bool);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  await tester.runAsync(() async {
    final records = PersonalRecords(phone.db);
    await records.seed();
    await phone.db
        .into(phone.db.transactions)
        .insert(
          TransactionsCompanion.insert(
            accountId: records.mpesa,
            occurredAt: eat(2026, 11, 18, 13),
            amountMinor: kes(1500),
            direction: TransactionDirection.inflow,
            kind: const Value(TransactionKind.received),
            source: TransactionSource.sms,
            counterpartyKind: const Value(PayeeIdentifierKind.phone),
            counterpartyValue: const Value('0700***001'),
          ),
        );
    await DriftOnboardingRepository(phone.db).markComplete();
  });
  await pumpApp(
    tester,
    db: phone.db,
    overrides: [
      clockProvider.overrideWithValue(() => personalNow),
      // Ask's rules reader and template sentences, as in a widget test.
      askReaderRuntimeOpenerProvider.overrideWithValue(null),
      askWriterRuntimeOpenerProvider.overrideWithValue(null),
      askModelGeneratorProvider.overrideWithValue(null),
      activeSpaceProvider.overrideWith((ref) => ref.watch(_openSpace)),
    ],
  );
  await _settle(tester);
  return phone;
}

/// The open space, which the spaces sheet changes before it opens Home.
final _openSpace = NotifierProvider<_OpenSpace, Space>(_OpenSpace.new);

class _OpenSpace extends Notifier<Space> {
  @override
  Space build() => Space.personal;

  void open(Space space) => state = space;
}

Future<void> _settle(WidgetTester tester) async {
  await settleFrames(tester);
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 10),
  );
}

GoRouter _router(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(PesaClarityApp)))
        .read(appRouterProvider);

/// The location of what shows on top.
String _at(WidgetTester tester) => _router(tester).state.uri.toString();

/// The phone's back button, and whether the app handled it.
Future<bool> _back(WidgetTester tester) async {
  final handled = await tester.binding.handlePopRoute();
  await _settle(tester);
  return handled;
}

/// Back, which should land on [location] (a location or a matcher of one)
/// without closing the app.
Future<void> _backTo(WidgetTester tester, _Phone phone, Object location) async {
  final exits = phone.exits;
  expect(await _back(tester), isTrue, reason: 'back towards $location');
  expect(_at(tester), location);
  expect(phone.exits, exits);
}

/// Back on Home with nothing left to undo: the app closes.
Future<void> _backLeaves(WidgetTester tester, _Phone phone) async {
  final exits = phone.exits;
  expect(_at(tester), AppRoutes.home);
  expect(await _back(tester), isFalse);
  expect(phone.exits, exits + 1);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await scrollTo(tester, finder);
  // Mid-screen, clear of iPhone's collapsed title bar at the top, now
  // that a tab's list scrolls on past the bars at its foot.
  await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _tab(WidgetTester tester, String label) => _tap(
  tester,
  find.descendant(
    of: find.byType(PillNavigationBar),
    matching: find.text(label),
  ),
);

/// Asks [question] on the open Ask screen.
Future<void> _ask(WidgetTester tester, String question) async {
  await tester.enterText(find.byKey(const Key('ask-input')), question);
  await tester.tap(find.byKey(const Key('ask-send')));
  await _settle(tester);
  expect(find.byKey(const Key('ask-see-all')), findsOneWidget);
}

/// Follows the link under the answer, which opens its tab, and says where
/// it led.
Future<String> _followAnswer(WidgetTester tester) async {
  await _tap(tester, find.byKey(const Key('ask-see-all')));
  expect(find.byKey(const Key('ask-input')), findsNothing);
  return _at(tester);
}

/// Ask shows the conversation as it was, at its answer.
void _expectAnswerAsLeft(WidgetTester tester) {
  final session = ProviderScope.containerOf(
    tester.element(find.byType(PesaClarityApp)),
  ).read(askControllerProvider);
  expect(session.messages.map((m) => m.text).first, _question);
  expect(find.byKey(const Key('ask-see-all')), findsOneWidget);
}

const _question = 'Show my biggest payments this month';

void main() {
  testAppWidgets('back after a Home figure returns to Home, then leaves', (
    tester,
  ) async {
    final phone = await _start(tester);
    for (final figure in ['moneyIn', 'spending', 'all']) {
      await _tap(tester, find.byKey(Key('home-figure-$figure')));
      expect(_at(tester), startsWith('/activity?'), reason: figure);
      await _backTo(tester, phone, AppRoutes.home);
    }
    await _backLeaves(tester, phone);
  });

  testAppWidgets('back after an Insights row or the breakdown returns there', (
    tester,
  ) async {
    final phone = await _start(tester);
    await _tab(tester, 'Insights');
    for (final row in ['finding-0', 'slice-0']) {
      await _tap(tester, find.byKey(Key(row)));
      expect(_at(tester), startsWith('/activity?'), reason: row);
      await _backTo(tester, phone, AppRoutes.insights);
    }

    final groceries = await tester.runAsync(
      () => (phone.db.select(
        phone.db.categories,
      )..where((c) => c.key.equals('groceries'))).getSingle(),
    );
    _router(tester).go(AppRoutes.categoryBreakdown(groceries!.id));
    await _settle(tester);
    await _tap(tester, find.byKey(const Key('breakdown-row-own')));
    expect(_at(tester), startsWith('/activity?'));
    await _backTo(tester, phone, AppRoutes.categoryBreakdown(groceries.id));
    await _backTo(tester, phone, AppRoutes.insights);
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });

  testAppWidgets('back after "not yet sorted" returns to Things to sort', (
    tester,
  ) async {
    final phone = await _start(tester);
    await _tap(tester, find.byKey(const Key('home-things-to-sort')));
    await _tap(tester, find.byKey(const Key('home-review')));
    expect(_at(tester), AppRoutes.notYetSorted);
    await _backTo(tester, phone, AppRoutes.thingsToSort);
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });

  testAppWidgets('back after an Ask link returns to the answer', (
    tester,
  ) async {
    final phone = await _start(tester);
    await _tap(tester, find.byKey(const Key('home-ask')));
    await _ask(tester, _question);
    expect(await _followAnswer(tester), startsWith('${AppRoutes.activity}?'));

    await _backTo(tester, phone, AppRoutes.ask);
    _expectAnswerAsLeft(tester);
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });

  testAppWidgets('back after an Ask link into the same tab returns to Ask', (
    tester,
  ) async {
    final phone = await _start(tester);
    // Activity filtered from Home shows the Ask bar.
    await _tap(tester, find.byKey(const Key('home-figure-spending')));
    await _tap(tester, find.byKey(const Key('ask-bar')));
    await _ask(tester, _question);
    final answer = await _followAnswer(tester);
    expect(answer, startsWith('${AppRoutes.activity}?'));

    await _backTo(tester, phone, startsWith(AppRoutes.ask));
    _expectAnswerAsLeft(tester);
    // Closing Ask is no jump of its own.
    await _backTo(tester, phone, answer);
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });

  testAppWidgets('back on another tab goes to Home, and a tab tap starts '
      'afresh', (tester) async {
    final phone = await _start(tester);
    for (final tab in ['Activity', 'Plan', 'Goals', 'Insights']) {
      await _tab(tester, tab);
      await _backTo(tester, phone, AppRoutes.home);
    }

    // Insights, a jump to Activity, then Plan from the tab bar: back no
    // longer returns to Insights.
    await _tab(tester, 'Insights');
    await _tap(tester, find.byKey(const Key('finding-0')));
    await _tab(tester, 'Plan');
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });

  testAppWidgets(
    'back closes a pushed screen or a sheet first, and only that',
    (tester) async {
      final phone = await _start(tester);
      await _tap(tester, find.byTooltip('Profile'));
      expect(_at(tester), AppRoutes.profile);
      await _backTo(tester, phone, AppRoutes.home);

      // A sheet over Activity after a jump: back closes it, then undoes the
      // jump.
      await _tap(tester, find.byKey(const Key('home-figure-spending')));
      await _tap(tester, find.text('Green Basket Grocers').first);
      expect(find.byType(TransactionSheet), findsOneWidget);
      expect(await _back(tester), isTrue);
      expect(find.byType(TransactionSheet), findsNothing);
      expect(_at(tester), startsWith('/activity?'));
      await _backTo(tester, phone, AppRoutes.home);

      // A screen of another tab opened over Home, then closed: back from
      // Home still leaves.
      final opened = _router(tester).push<void>(AppRoutes.tax);
      await _settle(tester);
      expect(_at(tester), AppRoutes.tax);
      await _backTo(tester, phone, AppRoutes.home);
      await opened;
      await _backLeaves(tester, phone);
    },
  );

  testAppWidgets('Android predictive back knows when back leaves the app', (
    tester,
  ) async {
    // The app tells the phone only once it is running.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final phone = await _start(tester);
    expect(phone.handlesBack.last, isFalse);
    await _tap(tester, find.byKey(const Key('home-figure-spending')));
    expect(phone.handlesBack.last, isTrue);

    // The whole back gesture, as Android sends it.
    Future<void> gesture(String method, [Object? arguments]) =>
        tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          SystemChannels.backGesture.name,
          SystemChannels.backGesture.codec.encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) {},
        );
    await gesture('startBackGesture', <String, Object?>{
      'touchOffset': [5.0, 300.0],
      'progress': 0.0,
      'swipeEdge': 0,
    });
    await gesture('commitBackGesture');
    await _settle(tester);
    expect(_at(tester), AppRoutes.home);
    expect(phone.exits, 0);
    expect(phone.handlesBack.last, isFalse);
  });

  testAppWidgets('on iPhone the edge swipe is as it was', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final phone = await _start(tester);
    Future<void> swipe() async {
      await tester.dragFrom(const Offset(5, 300), const Offset(500, 0));
      await _settle(tester);
    }

    // A pushed screen closes with it.
    await _tap(tester, find.byTooltip('Profile'));
    expect(_at(tester), AppRoutes.profile);
    await swipe();
    expect(_at(tester), AppRoutes.home);

    // A tab opened by a jump stays: iPhone has no back button to undo it,
    // and VoiceOver's escape gesture, which asks the app as back does, is
    // left to the phone as before.
    await _tap(tester, find.byKey(const Key('home-figure-spending')));
    await swipe();
    expect(_at(tester), startsWith('/activity?'));
    expect(await _back(tester), isFalse);
    expect(_at(tester), startsWith('/activity?'));
    expect(phone.handlesBack, isEmpty);
  });

  testAppWidgets('another space starts back afresh, and its own jumps undo', (
    tester,
  ) async {
    final phone = await _start(tester);
    // Statement import from the + button on Activity, then closed: Home,
    // with a jump to undo.
    await _tab(tester, 'Activity');
    _router(tester).go(AppRoutes.importStatement);
    await _settle(tester);
    await _backTo(tester, phone, AppRoutes.home);

    // The spaces sheet opens another space, then its Home.
    ProviderScope.containerOf(tester.element(find.byType(PesaClarityApp)))
        .read(_openSpace.notifier)
        .open(
          const Space(
            id: 'shop1',
            name: 'Mama Mboga',
            kind: SpaceKind.business,
          ),
        );
    _router(tester).go(AppRoutes.home);
    await _settle(tester);
    await _backLeaves(tester, phone);

    // A business's full records open from Money.
    await _tab(tester, 'Money');
    await _tap(tester, find.byKey(const Key('money-search')));
    expect(_at(tester), AppRoutes.activity);
    await _backTo(tester, phone, AppRoutes.money);
    await _backTo(tester, phone, AppRoutes.home);
    await _backLeaves(tester, phone);
  });
}
