import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:lets_play_cities/app_config.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/remote/api_repository_factory.dart';
import 'package:lets_play_cities/remote/auth.dart';
import 'package:lets_play_cities/remote/client/remote_game_client.dart';
import 'package:lets_play_cities/remote/game_connection.dart';
import 'package:lets_play_cities/remote/model/cloud_messages.dart';
import 'package:lets_play_cities/remote/model/social.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';
import 'package:lets_play_cities/screens/common/design/design.dart';
import 'package:lets_play_cities/screens/multiplayer/lan_scope.dart';
import 'package:lets_play_cities/screens/online/game_request_view.dart';
import 'package:lets_play_cities/screens/online/online_home_screen.dart';

import '../../i18n/translations_harness.dart';
import '../../remote/fake_api_repository_factory.dart';
import '../../remote/fake_game_connection.dart';
import 'online_fakes.dart';

class _FakePreferences extends Fake implements GamePreferences {
  @override
  GameVariant gameVariant = GameVariant.classic;

  @override
  bool get onlineChatEnabled => true;
}

class _PictureFactory extends FakeApiRepositoryFactory {
  _PictureFactory(super.repository);

  @override
  AppConfig get serverConfig => AppConfig.forHost('lps.test');
}

final _t = AppLocale.ru.buildSync();
final _me = remoteAccount(1, 'Мария');

const _request = GameRequest(2, 'Alice');

void main() {
  late FakeApiRepository repository;
  late _PictureFactory apiRepositories;
  late FakeGameConnection connection;

  setUp(() {
    registerFakeAchievements();
    repository = FakeApiRepository()
      ..profiles[2] = userProfile(2, 'Alice', friendship: Friendship.friends);
    apiRepositories = _PictureFactory(repository);
    connection = FakeGameConnection();
    GetIt.instance
      ..registerSingleton<GamePreferences>(_FakePreferences())
      ..registerSingleton<ApiRepositoryFactory>(apiRepositories)
      ..registerSingleton<AccountManager>(FakeAccountManager(_me))
      ..registerSingleton<GameConnection>(connection);
  });

  /// The radar of a waiting search never settles
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Widget app(Widget home) => withTranslations(MaterialApp(home: home));

  /// Shows the invitation over whatever the app shows
  Future<void> showRequest(
    WidgetTester tester, {
    GameRequest request = _request,
  }) async {
    // The sheet is as tall as its content
    tester.view.physicalSize = const Size(1200, 2400);
    addTearDown(tester.view.resetPhysicalSize);

    final context = tester.element(find.byType(Scaffold).first);
    showAppSheet<void>(
      context,
      builder: (_) => GameRequestView(
        request: request,
        connection: connection,
        apiRepositories: apiRepositories,
      ),
    );
    await settle(tester);
  }

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      app(
        RepositoryProvider<RemoteAccount>.value(
          value: _me,
          child: OnlineHomeScreen(onStarting: (_, _) {}),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> pumpPlainApp(WidgetTester tester) async {
    await tester.pumpWidget(app(const Scaffold(body: Text('menu'))));
    await settle(tester);
  }

  testWidgets('shows who invites, with accept and decline', (tester) async {
    await pumpPlainApp(tester);
    await showRequest(tester);

    expect(find.text(_t.online.invitesYou(name: 'Alice')), findsOneWidget);
    expect(find.text(_t.accept), findsOneWidget);
    expect(find.text(_t.decline), findsOneWidget);
    expect(find.byType(AppAvatar), findsOneWidget);
    expect(repository.userCalls, [false]);
  });

  testWidgets('an invitation to Route says so', (tester) async {
    await pumpPlainApp(tester);
    await showRequest(
      tester,
      request: const GameRequest(2, 'Alice', variant: GameVariant.route),
    );

    expect(find.text(_t.route.invitesYou(name: 'Alice')), findsOneWidget);
    expect(find.text(_t.online.invitesYou(name: 'Alice')), findsNothing);
    expect(find.text(_t.accept), findsOneWidget);
  });

  testWidgets('rebuilding the sheet keeps the profile it fetched', (
    tester,
  ) async {
    await pumpPlainApp(tester);
    await showRequest(tester);

    // The bottom sheet builds a new view while it is dragged.
    tester.view.physicalSize = const Size(1200, 2500);
    await settle(tester);

    expect(repository.userCalls, hasLength(1));
  });

  testWidgets('a name without a profile is still shown', (tester) async {
    repository.profiles.clear();
    await pumpPlainApp(tester);
    await showRequest(tester);

    expect(find.text(_t.online.invitesYou(name: 'Alice')), findsOneWidget);
    expect(find.text(_t.accept), findsOneWidget);
  });

  group('decline', () {
    testWidgets('sends inviteReply false over the shared connection and '
        'opens no home', (tester) async {
      await pumpPlainApp(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.decline));
      await settle(tester);

      expect(connection.sent, [const InviteReply(2, accept: false)]);
      expect(connection.connects, 1);
      expect(find.byType(GameRequestView), findsNothing);
      expect(find.byType(OnlineHomeScreen), findsNothing);
      // Nothing else uses the connection
      expect(connection.isConnected, isFalse);
    });

    testWidgets('closes the connection also when the reply fails', (
      tester,
    ) async {
      connection.failSend = true;
      await pumpPlainApp(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.decline));
      await settle(tester);

      expect(connection.isConnected, isFalse);
    });

    testWidgets('goes through the open home and keeps its connection', (
      tester,
    ) async {
      await pumpHome(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.decline));
      await settle(tester);

      expect(connection.sent, [const InviteReply(2, accept: false)]);
      expect(connection.connects, 1);
      expect(connection.isConnected, isTrue);
      expect(find.byType(GameRequestView), findsNothing);
      expect(find.byType(OnlineHomeScreen), findsOneWidget);
    });

    testWidgets('stays tappable by its text with a large font', (tester) async {
      await tester.pumpWidget(
        app(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: const Scaffold(body: Text('menu')),
          ),
        ),
      );
      await showRequest(tester);

      await tester.tap(find.text(AppLocale.ru.buildSync().decline));
      await settle(tester);

      expect(connection.sent, [const InviteReply(2, accept: false)]);
    });
  });

  group('inside a LAN game', () {
    late FakeGameConnection lanConnection;
    late FakeApiRepository lanRepository;

    setUp(() {
      lanConnection = FakeGameConnection();
      lanRepository = FakeApiRepository();
      GetIt.instance
        ..pushNewScope(scopeName: lanGameScopeName)
        ..registerSingleton<ApiRepositoryFactory>(
          _PictureFactory(lanRepository),
        )
        ..registerSingleton<GameConnection>(lanConnection);
    });

    testWidgets('decline goes to the main connection and leaves the LAN '
        'one alone', (tester) async {
      await pumpPlainApp(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.decline));
      await settle(tester);

      expect(connection.sent, [const InviteReply(2, accept: false)]);
      expect(connection.isConnected, isFalse);
      expect(lanConnection.sent, isEmpty);
      expect(lanConnection.connects, 0);
      expect(lanRepository.userCalls, isEmpty);
      expect(repository.userCalls, [false]);
    });

    testWidgets('accept is hidden', (tester) async {
      await pumpPlainApp(tester);
      await showRequest(tester);

      expect(find.text(_t.accept), findsNothing);
      expect(find.text(_t.decline), findsOneWidget);
    });
  });

  group('accept', () {
    testWidgets('routes into the open home and replies true on its '
        'connection', (tester) async {
      await pumpHome(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.accept));
      await settle(tester);

      expect(find.byType(OnlineHomeScreen), findsOneWidget);
      expect(find.byType(GameRequestView), findsNothing);
      expect(connection.sent, [const InviteReply(2, accept: true)]);
      expect(connection.connects, 1);
      expect(find.text(_t.online.connectingToServer), findsOneWidget);
    });

    testWidgets('pops the screens above the open home', (tester) async {
      await pumpHome(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('friends')),
        ),
      );
      await settle(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.accept));
      await settle(tester);

      expect(find.text('friends'), findsNothing);
      expect(find.byType(OnlineHomeScreen), findsOneWidget);
      expect(connection.sent, [const InviteReply(2, accept: true)]);
      expect(connection.connects, 1);
    });

    testWidgets('opens the online home when none is open, once', (
      tester,
    ) async {
      await pumpPlainApp(tester);
      await showRequest(tester);

      await tester.tap(find.text(_t.accept));
      await settle(tester);

      expect(find.byType(OnlineHomeScreen), findsOneWidget);
      expect(find.byType(GameRequestView), findsNothing);
      expect(connection.sent, [const InviteReply(2, accept: true)]);
      expect(connection.connects, 1);
    });

    testWidgets('an answer to a withdrawn invitation says it is not valid '
        'any more', (tester) async {
      await pumpHome(tester);
      await showRequest(tester);
      await tester.tap(find.text(_t.accept));
      await settle(tester);

      connection.receive(const InviteStatus(2, InviteStatusKind.expired));
      await settle(tester);

      expect(
        find.text(_t.online.invitationResult.replyExpired),
        findsOneWidget,
      );
    });

    testWidgets('invalid_state ends the wait with an error', (tester) async {
      await pumpHome(tester);
      await showRequest(tester);
      await tester.tap(find.text(_t.accept));
      await settle(tester);

      connection.receive(const ProtocolError(ProtocolError.invalidState));
      await settle(tester);

      expect(find.text(_t.online.connectingToServer), findsNothing);
      expect(
        find.text(_t.online.invitationResult.replyRejected),
        findsOneWidget,
      );
      expect(find.text(_t.online.connect), findsOneWidget);
    });

    testWidgets('during a game on the connection without a home accept is '
        'hidden and decline keeps the connection', (tester) async {
      final client = RemoteGameClient(connection, isLocal: false);
      await tester.runAsync(client.find);
      client.configFor(
        const Match(
          gameId: 1,
          opponent: MatchOpponent(
            id: 3,
            name: 'Пётр',
            friendship: Friendship.none,
          ),
          youStart: true,
          moveTimeSec: 30,
        ),
      );
      await pumpPlainApp(tester);
      await showRequest(tester);

      expect(find.text(_t.accept), findsNothing);

      await tester.tap(find.text(_t.decline));
      await settle(tester);

      expect(connection.sent.last, const InviteReply(2, accept: false));
      expect(connection.isConnected, isTrue);
    });

    testWidgets('during a network game accept is hidden', (tester) async {
      await pumpHome(tester);
      // The match of a find starts the game that now runs
      await tester.tap(find.text(_t.online.connect));
      await settle(tester);
      connection.receive(
        const Match(
          gameId: 1,
          opponent: MatchOpponent(
            id: 3,
            name: 'Пётр',
            friendship: Friendship.none,
          ),
          youStart: true,
          moveTimeSec: 30,
        ),
      );
      await settle(tester);
      await showRequest(tester);

      expect(find.text(_t.accept), findsNothing);
      expect(find.text(_t.decline), findsOneWidget);
    });
  });
}
