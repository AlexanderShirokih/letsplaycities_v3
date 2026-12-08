import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:lets_play_cities/app_config.dart';
import 'package:lets_play_cities/base/game/game_config.dart';
import 'package:lets_play_cities/base/game/game_mode.dart';
import 'package:lets_play_cities/base/remote/bloc/waiting_room_bloc.dart'
    show InvitePressed;
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/remote/api_repository_factory.dart';
import 'package:lets_play_cities/remote/auth.dart';
import 'package:lets_play_cities/remote/client/api_exception.dart';
import 'package:lets_play_cities/remote/client/base_socket_connector.dart';
import 'package:lets_play_cities/remote/game_connection.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/model/social.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';
import 'package:lets_play_cities/screens/online/common_online_widgets.dart';
import 'package:lets_play_cities/screens/online/friends.dart';
import 'package:lets_play_cities/screens/online/login_screen.dart';
import 'package:lets_play_cities/screens/online/online_home_screen.dart';
import 'package:lets_play_cities/screens/online/profile.dart';

import '../../i18n/translations_harness.dart';
import '../../remote/fake_api_repository_factory.dart';
import '../../remote/fake_game_connection.dart';
import 'online_fakes.dart';

/// A socket that welcomes every hello at once and keeps what was sent
class _FakeConnector implements AbstractSocketConnector {
  final controller = StreamController<SocketMessage>.broadcast();
  final sent = <ClientGameMessage>[];

  @override
  void connect() => scheduleMicrotask(
    () => controller.add(SocketMessage(SocketMessageType.connected)),
  );

  @override
  Stream<SocketMessage> get messageStream => controller.stream;

  @override
  void sendData(String data) {
    final message = _decodeClient(data);
    sent.add(message);
    if (message is Hello) {
      scheduleMicrotask(
        () => controller.add(
          SocketMessage(
            SocketMessageType.data,
            '{"type":"welcome","user":{"id":1,"name":"Мария",'
            '"avatarHash":null,"provider":"native",'
            '"lastSeenAt":1762560000000}}',
          ),
        ),
      );
    }
  }

  @override
  Future<void> close() async {}

  /// The server sends [json]
  void serverSays(String json) =>
      controller.add(SocketMessage(SocketMessageType.data, json));
}

ClientGameMessage _decodeClient(String data) => switch (data) {
  _ when data.contains('"hello"') => const Hello(protocol: 1, client: ''),
  _ when data.contains('"find"') => const Find(),
  _ when data.contains('"cancel"') => const Cancel(),
  _ when data.contains('"invite"') => Invite(
    int.parse(RegExp(r'"userId":(\d+)').firstMatch(data)!.group(1)!),
  ),
  _ => throw StateError('Unexpected message $data'),
};

class _FakePreferences extends Fake implements GamePreferences {
  @override
  GameVariant gameVariant = GameVariant.classic;

  @override
  bool get onlineChatEnabled => true;

  @override
  String get lastNativeLogin => 'Мария';
}

class _PictureFactory extends FakeApiRepositoryFactory {
  _PictureFactory(super.repository);

  @override
  AppConfig get serverConfig => AppConfig.forHost('lps.test');
}

/// Signs in until the token is dropped; then nobody is signed in.
class _SessionAccountManager extends FakeAccountManager {
  _SessionAccountManager(super.account);

  @override
  Future<RemoteAccount?> trySilentNative() async => null;
}

final _t = AppLocale.ru.buildSync();
final _me = remoteAccount(1, 'Мария');

void main() {
  late FakeApiRepository repository;
  late _SessionAccountManager accountManager;
  late DateTime now;

  setUp(() {
    registerFakeAchievements();
    repository = FakeApiRepository();
    accountManager = _SessionAccountManager(_me);
    now = DateTime(2026, 11, 9, 12);
    GetIt.instance
      ..registerSingleton<GamePreferences>(_FakePreferences())
      ..registerSingleton<ApiRepositoryFactory>(_PictureFactory(repository))
      ..registerSingleton<AccountManager>(accountManager);
  });

  FakeGameConnection useFakeConnection() {
    final connection = FakeGameConnection();
    GetIt.instance.registerSingleton<GameConnection>(connection);

    return connection;
  }

  Widget app(Widget home) => withTranslations(MaterialApp(home: home));

  Widget home({LpsUser? invite, List<GameConfig>? started}) =>
      RepositoryProvider<RemoteAccount>.value(
        value: _me,
        child: OnlineHomeScreen(
          initialEvent: invite == null ? null : InvitePressed(invite),
          clock: () => now,
          onStarting: (_, config) => started?.add(config),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
  }

  testWidgets('find shows the search with its timer and starts the game', (
    tester,
  ) async {
    final connection = useFakeConnection();
    final started = <GameConfig>[];
    await tester.pumpWidget(app(home(started: started)));
    await settle(tester);
    expect(find.text(_t.online.friendsTab), findsOneWidget);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    expect(find.text(_t.online.connectingToServer), findsOneWidget);

    connection.receive(const Queued());
    await settle(tester);
    expect(find.text(_t.online.awaitingForOpp), findsOneWidget);
    expect(find.text('0:00'), findsOneWidget);
    // Nothing but the search while it runs
    expect(find.text(_t.online.friendsTab), findsNothing);

    now = now.add(const Duration(seconds: 67));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1:07'), findsOneWidget);

    connection.receive(
      const Match(
        gameId: 1,
        opponent: MatchOpponent(
          id: 2,
          name: 'Пётр',
          friendship: Friendship.none,
        ),
        youStart: true,
        moveTimeSec: 30,
      ),
    );
    await settle(tester);

    expect(started.single.gameMode, GameMode.network);
    expect(connection.sent, [const Find()]);
    expect(find.text(_t.online.connect), findsOneWidget);
  });

  testWidgets('cancel while queued sends cancel and shows find again', (
    tester,
  ) async {
    final connection = useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.receive(const Queued());
    await settle(tester);
    await tester.tap(find.text(_t.cancel));
    await settle(tester);

    expect(connection.sent, [const Find(), const Cancel()]);
    expect(find.text(_t.online.connect), findsOneWidget);
  });

  testWidgets('online home shows up to 3 friends, fresh first', (tester) async {
    useFakeConnection();
    final realNow = DateTime.now();
    repository.friendEntries = [
      friendEntry(
        2,
        'Старый',
        FriendStatus.friends,
        lastSeenAt: realNow.subtract(const Duration(days: 9)),
      ),
      friendEntry(
        3,
        'Сейчас',
        FriendStatus.friends,
        lastSeenAt: realNow.subtract(const Duration(minutes: 1)),
      ),
      friendEntry(
        4,
        'Вчера',
        FriendStatus.friends,
        lastSeenAt: realNow.subtract(const Duration(days: 1)),
      ),
      friendEntry(5, 'Заявка', FriendStatus.incoming, lastSeenAt: realNow),
      friendEntry(
        6,
        'Неделя',
        FriendStatus.friends,
        lastSeenAt: realNow.subtract(const Duration(days: 7)),
      ),
    ];

    await tester.pumpWidget(app(home()));
    await settle(tester);

    expect(find.text(_t.online.friendsTab), findsOneWidget);
    expect(find.text(_t.online.allFriends), findsOneWidget);
    final names = ['Сейчас', 'Вчера', 'Неделя'];
    final tops = [
      for (final name in names) tester.getTopLeft(find.text(name)).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(find.text('Старый'), findsNothing);
    expect(find.text('Заявка'), findsNothing);
    expect(find.text(_t.online.inviteShort), findsNWidgets(3));
    expect(find.bySemanticsLabel(RegExp(_t.online.lastSeen.now)), findsOne);
  });

  testWidgets('without friends the block hints at what will be there', (
    tester,
  ) async {
    useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);

    expect(find.text(_t.online.friendsTab), findsOneWidget);
    expect(find.text(_t.online.friendsHint), findsOneWidget);
    expect(find.text(_t.online.allFriends), findsNothing);
  });

  testWidgets('an invitation shows its status with cancel, then its result', (
    tester,
  ) async {
    final connection = useFakeConnection();
    repository.friendEntries = [friendEntry(2, 'Пётр', FriendStatus.friends)];
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.inviteShort));
    await settle(tester);
    expect(find.text(_t.online.awaitingForInvite(login: 'Пётр')), findsOne);
    expect(find.text(_t.online.cancelInvite), findsOneWidget);

    connection.receive(const InviteStatus(2, InviteStatusKind.sent));
    await settle(tester);
    expect(find.text(_t.online.awaitingForInvite(login: 'Пётр')), findsOne);

    connection.receive(const InviteStatus(2, InviteStatusKind.declined));
    await settle(tester);
    expect(find.text(_t.online.invitationResult.declined), findsOneWidget);
    expect(find.text(_t.online.connect), findsOneWidget);
    expect(connection.sent, [const Invite(2)]);
  });

  testWidgets('rate_limited shows the wait message', (tester) async {
    final connection = useFakeConnection();
    final friend = lpsUser(2, 'Пётр');
    await tester.pumpWidget(app(home(invite: friend)));
    await settle(tester);

    connection.receive(const ProtocolError(ProtocolError.rateLimited));
    await settle(tester);

    expect(find.text(_t.online.rateLimited), findsOneWidget);
    expect(find.byType(ConnectionErrorView), findsNothing);
  });

  testWidgets('a lost connection shows no connection, retry searches again', (
    tester,
  ) async {
    final connection = useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.drop();
    await settle(tester);

    expect(find.text(_t.online.noConnection), findsOneWidget);
    expect(find.text(_t.online.noConnectionHint), findsOneWidget);
    expect(find.text(_t.online.toMenu), findsOneWidget);

    await tester.tap(find.text(_t.online.reload));
    await settle(tester);

    expect(connection.sent, [const Find(), const Find()]);
  });

  testWidgets('another device shows the replaced text', (tester) async {
    final connection = useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.receive(const ProtocolError(ProtocolError.replaced));
    await settle(tester);

    expect(find.text(_t.online.replaced), findsOneWidget);
  });

  testWidgets('a refused upgrade asks to sign in again', (tester) async {
    GetIt.instance.registerSingleton<GameConnection>(_RefusedConnection());
    await tester.pumpWidget(app(home()));
    await settle(tester);

    accountManager.account = null;
    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
  });

  testWidgets('invite from friends reuses one connection', (tester) async {
    final connectors = <_FakeConnector>[];
    GetIt.instance.registerSingleton<GameConnection>(
      GameConnection(
        url: 'wss://lps.test/v1/game',
        headers: () async => const {},
        clientName: 'lps-flutter/test',
        playerName: () => 'Мария',
        connectorFactory: (_, _) {
          final connector = _FakeConnector();
          connectors.add(connector);

          return connector;
        },
      ),
    );
    repository.friendEntries = [
      friendEntry(2, 'Пётр', FriendStatus.friends, lastSeenAt: DateTime.now()),
    ];
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    await tester.tap(find.text(_t.cancel));
    await settle(tester);

    await tester.tap(find.text(_t.online.allFriends));
    await tester.pumpAndSettle();
    expect(find.byType(OnlineFriendsScreen), findsOneWidget);
    await tester.tap(find.text(_t.online.inviteShort));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(OnlineFriendsScreen), findsNothing);
    expect(find.text(_t.online.awaitingForInvite(login: 'Пётр')), findsOne);
    expect(connectors, hasLength(1));
    expect(connectors.single.sent, [
      const Hello(protocol: 1, client: ''),
      const Find(),
      const Cancel(),
      const Invite(2),
    ]);
  });

  testWidgets('Пригласить without a callback opens the online home', (
    tester,
  ) async {
    final connection = useFakeConnection();
    repository.friendEntries = [
      friendEntry(2, 'Пётр', FriendStatus.friends, lastSeenAt: DateTime.now()),
    ];
    await tester.pumpWidget(
      hostScreen(const OnlineFriendsScreen(), repository: repository),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text(_t.online.inviteShort));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(OnlineHomeScreen), findsOneWidget);
    expect(find.text(_t.online.awaitingForInvite(login: 'Пётр')), findsOne);
    expect(connection.sent, [const Invite(2)]);
  });

  testWidgets('the search and the friends fit 320 px at text scale 1.3', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final connection = useFakeConnection();
    repository.friendEntries = [
      for (var id = 2; id < 5; id++)
        friendEntry(
          id,
          'Константин Константинопольский $id',
          FriendStatus.friends,
          lastSeenAt: DateTime.now(),
        ),
    ];
    await tester.pumpWidget(
      withTranslations(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: home(),
        ),
      ),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text(_t.online.inviteShort).first);
    await settle(tester);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text(_t.online.cancelInvite));
    await settle(tester);
    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.receive(const Queued());
    await settle(tester);
    expect(tester.takeException(), isNull);

    connection.drop();
    await settle(tester);
    expect(find.text(_t.online.noConnection), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Пригласить from a friend profile returns to the one home', (
    tester,
  ) async {
    final connection = useFakeConnection();
    repository
      ..friendEntries = [
        friendEntry(
          2,
          'Пётр',
          FriendStatus.friends,
          lastSeenAt: DateTime.now(),
        ),
      ]
      ..profiles = {2: userProfile(2, 'Пётр', friendship: Friendship.friends)};
    await tester.pumpWidget(app(home()));
    await settle(tester);

    await tester.tap(find.text(_t.online.allFriends));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пётр'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_t.online.invite));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(OnlineHomeScreen, skipOffstage: false), findsOneWidget);
    expect(find.text(_t.online.awaitingForInvite(login: 'Пётр')), findsOne);
    expect(connection.sent, [const Invite(2)]);
  });

  testWidgets('Пригласить from a results opponent returns to the one home', (
    tester,
  ) async {
    final connection = useFakeConnection();
    repository.profiles = {
      3: userProfile(3, 'Анна', friendship: Friendship.friends),
    };
    await tester.pumpWidget(app(home()));
    await settle(tester);

    // What a tap on the opponent of the results opens
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const OnlineProfileViewStandalone(3),
            ),
          ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(_t.online.invite));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(OnlineHomeScreen, skipOffstage: false), findsOneWidget);
    expect(find.byType(OnlineProfileViewStandalone), findsNothing);
    expect(find.text(_t.online.awaitingForInvite(login: 'Анна')), findsOne);
    expect(connection.connects, 1);
    expect(connection.sent, [const Invite(3)]);
  });

  testWidgets('leaving the online home closes the connection', (tester) async {
    final connection = useFakeConnection();
    await tester.pumpWidget(app(const Scaffold(body: Text('menu'))));
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => home())),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.receive(const Queued());
    await settle(tester);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('menu'), findsOneWidget);
    expect(connection.sent, [const Find(), const Cancel()]);
    expect(connection.isConnected, isFalse);
  });

  testWidgets('a home that closes above another leaves that one current', (
    tester,
  ) async {
    useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);
    final first = OnlineHomeHandle.current;

    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(MaterialPageRoute<void>(builder: (_) => home())),
    );
    await tester.pumpAndSettle();
    expect(OnlineHomeHandle.current, isNot(same(first)));

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    expect(first, isNotNull);
    expect(OnlineHomeHandle.current, same(first));
  });

  testWidgets('the background cancels the search and closes the connection', (
    tester,
  ) async {
    final connection = useFakeConnection();
    await tester.pumpWidget(app(home()));
    await settle(tester);
    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connection.receive(const Queued());
    await settle(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await settle(tester);

    expect(connection.sent, [const Find(), const Cancel()]);
    expect(connection.isConnected, isFalse);
    expect(find.text(_t.online.connect), findsOneWidget);
  });

  testWidgets('after a game find again uses the same connection', (
    tester,
  ) async {
    final connectors = <_FakeConnector>[];
    GetIt.instance.registerSingleton<GameConnection>(
      GameConnection(
        url: 'wss://lps.test/v1/game',
        headers: () async => const {},
        clientName: 'lps-flutter/test',
        playerName: () => 'Мария',
        connectorFactory: (_, _) {
          final connector = _FakeConnector();
          connectors.add(connector);

          return connector;
        },
      ),
    );
    await tester.pumpWidget(
      app(
        RepositoryProvider<RemoteAccount>.value(
          value: _me,
          child: OnlineHomeScreen(
            onStarting: (context, _) => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const Text('game'))),
          ),
        ),
      ),
    );
    await settle(tester);

    await tester.tap(find.text(_t.online.connect));
    await settle(tester);
    connectors.single
      ..serverSays('{"type":"queued"}')
      ..serverSays(
        '{"type":"match","gameId":1,"opponent":{"id":2,"name":"Пётр",'
        '"avatarHash":null,"friendship":"none"},"youStart":true,'
        '"moveTimeSec":30}',
      );
    await tester.pumpAndSettle();
    expect(find.text('game'), findsOneWidget);

    connectors.single.serverSays(
      '{"type":"gameOver","reason":"surrender","loser":2,"words":0,'
      '"durationSec":5}',
    );
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text(_t.online.connect));
    await settle(tester);

    expect(connectors, hasLength(1));
    expect(connectors.single.sent, [
      const Hello(protocol: 1, client: ''),
      const Find(),
      const Find(),
    ]);
  });

  testWidgets('the screen looks for a newer dictionary as it opens', (
    tester,
  ) async {
    useFakeConnection();
    var checks = 0;
    await tester.pumpWidget(
      app(
        RepositoryProvider<RemoteAccount>.value(
          value: _me,
          child: OnlineHomeScreen(checkDictionary: () async => checks++),
        ),
      ),
    );
    await settle(tester);

    expect(checks, 1);
  });

  testWidgets('a failed dictionary check does not stop the screen', (
    tester,
  ) async {
    useFakeConnection();
    await tester.pumpWidget(
      app(
        RepositoryProvider<RemoteAccount>.value(
          value: _me,
          child: OnlineHomeScreen(
            checkDictionary: () async => throw StateError('offline'),
          ),
        ),
      ),
    );
    await settle(tester);

    expect(find.text(_t.online.connect), findsOneWidget);
  });

  group('route', () {
    setUp(() {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.views.first
        ..physicalSize = const Size(400, 1400)
        ..devicePixelRatio = 1;
    });

    tearDown(() {
      final binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.platformDispatcher.views.first
        ..resetPhysicalSize()
        ..resetDevicePixelRatio();
    });

    const dmitry = WaitingPlayer(
      id: 7,
      name: 'Дмитрий',
      variant: GameVariant.classic,
    );
    const anna = WaitingPlayer(
      id: 8,
      name: 'Анна',
      variant: GameVariant.classic,
    );
    const igor = WaitingPlayer(
      id: 9,
      name: 'Игорь',
      variant: GameVariant.route,
    );

    _FakePreferences prefs() =>
        GetIt.instance.get<GamePreferences>() as _FakePreferences;

    // Tall enough for the switch, the search and the players at once
    Widget routeHome({GameVariant? variant, List<GameConfig>? started}) =>
        RepositoryProvider<RemoteAccount>.value(
          value: _me,
          child: OnlineHomeScreen(
            variant: variant,
            clock: () => now,
            onStarting: (_, config) => started?.add(config),
          ),
        );

    Future<FakeGameConnection> queued(
      WidgetTester tester, {
      GameVariant variant = GameVariant.route,
      bool serverHasRoute = true,
    }) async {
      final connection = useFakeConnection();
      if (serverHasRoute) connection.serverFeatures = const ['route'];
      await tester.pumpWidget(app(routeHome(variant: variant)));
      await settle(tester);
      await tester.tap(find.text(_t.online.connect));
      await settle(tester);
      connection.receive(const Queued());
      await settle(tester);

      return connection;
    }

    testWidgets('the switch starts with the choice of the main screen', (
      tester,
    ) async {
      prefs().gameVariant = GameVariant.route;
      useFakeConnection();
      await tester.pumpWidget(app(routeHome()));
      await settle(tester);

      expect(find.text(_t.route.hintRoute), findsOneWidget);
      expect(find.text(_t.route.hintClassic), findsNothing);
    });

    testWidgets('a tap on a segment stores the choice', (tester) async {
      useFakeConnection();
      await tester.pumpWidget(app(routeHome(variant: GameVariant.classic)));
      await settle(tester);

      await tester.tap(find.text(_t.route.variantRoute));
      await settle(tester);

      expect(prefs().gameVariant, GameVariant.route);
      expect(find.text(_t.route.hintRoute), findsOneWidget);
    });

    testWidgets('the search names the rules and asks for them', (tester) async {
      final connection = await queued(tester);

      expect(connection.sent, [const Find(variant: GameVariant.route)]);
      expect(find.text(_t.online.awaitingForOpp), findsOneWidget);
      // The segment and the line of the search
      expect(find.text(_t.route.variantRoute), findsNWidgets(2));
    });

    testWidgets('a pick in the queue moves to the other queue', (tester) async {
      final connection = await queued(tester);

      await tester.tap(find.text(_t.route.variantClassic).first);
      await settle(tester);

      expect(connection.sent, [
        const Find(variant: GameVariant.route),
        const Find(),
      ]);
      expect(prefs().gameVariant, GameVariant.classic);
    });

    testWidgets('one waiting player shows with the hint', (tester) async {
      final connection = await queued(tester);

      connection.receive(const Waiting([dmitry]));
      await settle(tester);

      expect(find.text(_t.route.waitingTitle), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Дмитрий'), findsOneWidget);
      expect(find.text(_t.route.play), findsOneWidget);
      expect(find.text(_t.route.waitingHint), findsOneWidget);
      // Nothing but the search while it runs
      expect(find.text(_t.online.friendsTab), findsNothing);
    });

    testWidgets('three waiting players show two rows and «Ещё 1»', (
      tester,
    ) async {
      final connection = await queued(tester);

      connection.receive(const Waiting([dmitry, anna, igor]));
      await settle(tester);

      expect(find.text('3'), findsOneWidget);
      expect(find.text('Дмитрий'), findsOneWidget);
      expect(find.text('Анна'), findsOneWidget);
      expect(find.text('Игорь'), findsNothing);
      expect(find.text(_t.route.moreWaiting(n: 1)), findsOneWidget);
      expect(find.text(_t.route.waitingHint), findsNothing);

      await tester.tap(find.text(_t.route.moreWaiting(n: 1)));
      await settle(tester);

      expect(find.text('Игорь'), findsOneWidget);
      expect(find.text(_t.route.moreWaiting(n: 1)), findsNothing);
    });

    testWidgets('an empty list removes the block', (tester) async {
      final connection = await queued(tester);
      connection.receive(const Waiting([dmitry]));
      await settle(tester);

      connection.receive(const Waiting([]));
      await settle(tester);

      expect(find.text(_t.route.waitingTitle), findsNothing);
    });

    testWidgets('«Играть» finds in the mode of the player, not stored', (
      tester,
    ) async {
      final connection = await queued(tester);
      connection.receive(const Waiting([dmitry]));
      await settle(tester);

      await tester.tap(find.text(_t.route.play));
      await settle(tester);

      expect(connection.sent.last, const Find());
      expect(prefs().gameVariant, GameVariant.classic);
      // The segment follows the game
      expect(find.text(_t.route.hintClassic), findsOneWidget);
    });

    testWidgets('a server without route: classic, route off, a hint', (
      tester,
    ) async {
      prefs().gameVariant = GameVariant.route;
      final connection = await queued(tester, serverHasRoute: false);

      expect(connection.sent, isEmpty);
      expect(find.text(_t.route.unavailableOnline), findsNWidgets(2));
      expect(find.text(_t.route.playClassic), findsOneWidget);
      // The stored choice stays
      expect(prefs().gameVariant, GameVariant.route);

      // The segment of Route does not answer
      await tester.tap(find.text(_t.route.variantRoute));
      await settle(tester);
      expect(prefs().gameVariant, GameVariant.route);

      await tester.tap(find.text(_t.route.playClassic));
      await settle(tester);

      expect(connection.sent, [const Find()]);
      expect(prefs().gameVariant, GameVariant.route);
    });

    testWidgets('a server without route: the friend is invited in classic', (
      tester,
    ) async {
      prefs().gameVariant = GameVariant.route;
      final connection = useFakeConnection();
      repository.friendEntries = [
        friendEntry(
          2,
          'Пётр',
          FriendStatus.friends,
          lastSeenAt: DateTime.now(),
        ),
      ];
      await tester.pumpWidget(app(routeHome()));
      await settle(tester);

      await tester.tap(find.text(_t.online.inviteShort));
      await settle(tester);
      expect(connection.sent, isEmpty);

      await tester.tap(find.text(_t.route.playClassic));
      await settle(tester);

      expect(connection.sent, [const Invite(2)]);
      expect(prefs().gameVariant, GameVariant.route);
    });

    testWidgets('an invitation goes out in the rules on the switch', (
      tester,
    ) async {
      final connection = useFakeConnection()..serverFeatures = const ['route'];
      repository.friendEntries = [
        friendEntry(
          2,
          'Пётр',
          FriendStatus.friends,
          lastSeenAt: DateTime.now(),
        ),
      ];
      await tester.pumpWidget(app(routeHome(variant: GameVariant.route)));
      await settle(tester);

      await tester.tap(find.text(_t.online.inviteShort));
      await settle(tester);

      expect(connection.sent, [const Invite(2, variant: GameVariant.route)]);
    });

    testWidgets('outdated says the friend has an old version', (tester) async {
      final connection = useFakeConnection()..serverFeatures = const ['route'];
      await tester.pumpWidget(
        app(
          RepositoryProvider<RemoteAccount>.value(
            value: _me,
            child: OnlineHomeScreen(
              variant: GameVariant.route,
              initialEvent: InvitePressed(lpsUser(2, 'Пётр')),
              clock: () => now,
              onStarting: (_, _) {},
            ),
          ),
        ),
      );
      await settle(tester);

      connection.receive(const InviteStatus(2, InviteStatusKind.outdated));
      await settle(tester);

      expect(find.text(_t.online.invitationResult.outdated), findsOneWidget);
    });
  });
}

/// Every upgrade is refused with 401
class _RefusedConnection extends FakeGameConnection {
  @override
  Future<LpsUser> ensureConnected() async =>
      throw const UnauthorizedException(401, 'unauthorized');
}
