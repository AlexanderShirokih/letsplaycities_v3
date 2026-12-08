@Timeout(Duration(seconds: 5))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/game/game_mode.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/base/game_session.dart';
import 'package:lets_play_cities/base/remote/bloc/waiting_room_bloc.dart';
import 'package:lets_play_cities/remote/client/api_exception.dart';
import 'package:lets_play_cities/remote/client/remote_game_client.dart';
import 'package:lets_play_cities/remote/exceptions.dart';
import 'package:lets_play_cities/remote/game_connection.dart';
import 'package:lets_play_cities/remote/model/lps_user.dart';
import 'package:lets_play_cities/remote/model/social.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart'
    as protocol;

import '../../../remote/fake_game_connection.dart';

/// Opens only when the test completes [opened], or fails with its error
class _SlowConnection extends FakeGameConnection {
  final opened = Completer<void>();

  @override
  Future<LpsUser> ensureConnected() async {
    await opened.future;

    return super.ensureConnected();
  }
}

final _friend = LpsUser(
  id: 2,
  name: 'Пётр',
  provider: 'native',
  lastSeenAt: DateTime(2026),
);

const _match = protocol.Match(
  gameId: 5,
  opponent: protocol.MatchOpponent(
    id: 2,
    name: 'Пётр',
    friendship: Friendship.friends,
  ),
  youStart: true,
  moveTimeSec: 30,
);

final _now = DateTime(2026, 11, 9, 12);

class _FakeSession extends Fake implements GameSession {}

void main() {
  late FakeGameConnection connection;
  late WaitingRoomBloc bloc;
  late List<WaitingRoomState> states;

  WaitingRoomBloc createBloc([FakeGameConnection? custom]) {
    connection = custom ?? connection;
    final created = WaitingRoomBloc(
      RemoteGameClient(connection, isLocal: false),
      clock: () => _now,
    );
    created.stream.listen(states.add);

    return created;
  }

  setUp(() {
    connection = FakeGameConnection();
    states = [];
    bloc = createBloc();
  });

  tearDown(() async {
    if (!bloc.isClosed) await bloc.close();
  });

  test('find → queued → match → starting', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();
    connection.receive(_match);
    await pumpEventQueue();

    expect(states, [
      const Connecting(),
      Queued(_now),
      isA<Starting>().having(
        (s) => s.config.gameMode,
        'gameMode',
        GameMode.network,
      ),
      const Idle(),
    ]);
    expect(connection.sent, [const protocol.Find()]);
  });

  test('invite → sent stays inviting → declined finishes', () async {
    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();
    connection.receive(
      const protocol.InviteStatus(2, protocol.InviteStatusKind.sent),
    );
    await pumpEventQueue();
    connection.receive(
      const protocol.InviteStatus(2, protocol.InviteStatusKind.declined),
    );
    await pumpEventQueue();
    await bloc.close();

    expect(states, [
      Inviting(_friend),
      InviteFinished(_friend, protocol.InviteStatusKind.declined),
    ]);
    // A finished invitation has nothing to cancel
    expect(connection.sent, [const protocol.Invite(2)]);
  });

  test('invite expired finishes with expired', () async {
    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();
    connection.receive(
      const protocol.InviteStatus(2, protocol.InviteStatusKind.expired),
    );
    await pumpEventQueue();

    expect(
      bloc.state,
      InviteFinished(_friend, protocol.InviteStatusKind.expired),
    );
  });

  test('cancel while queued sends cancel and returns idle', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    bloc.add(const CancelPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    expect(bloc.state, const Idle());
    expect(connection.sent, [const protocol.Find(), const protocol.Cancel()]);
  });

  test('rate_limited shows wait message', () async {
    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();
    connection.receive(
      const protocol.ProtocolError(protocol.ProtocolError.rateLimited),
    );
    await pumpEventQueue();

    expect(bloc.state, RateLimited(_friend));
  });

  test('invalid_state while queued changes nothing', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();
    connection.receive(
      const protocol.ProtocolError(protocol.ProtocolError.invalidState),
    );
    await pumpEventQueue();

    expect(bloc.state, Queued(_now));
  });

  test(
    'replaced fails with replaced, the close after it changes nothing',
    () async {
      bloc.add(const FindPressed());
      await pumpEventQueue();
      connection.receive(
        const protocol.ProtocolError(protocol.ProtocolError.replaced),
      );
      await pumpEventQueue();
      connection.drop(code: 1001);
      await pumpEventQueue();

      expect(states.whereType<Failed>(), hasLength(1));
      expect(
        bloc.state,
        isA<Failed>().having(
          (s) => s.error,
          'error',
          isA<ProtocolErrorException>().having(
            (e) => e.code,
            'code',
            'replaced',
          ),
        ),
      );
    },
  );

  test('a close for a sign-out fails as unauthorized', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.drop(reason: GameConnection.signedOut);
    await pumpEventQueue();

    expect(
      bloc.state,
      isA<Failed>().having(
        (s) => s.error,
        'error',
        isA<UnauthorizedException>(),
      ),
    );
  });

  test('a close for a replacement fails with replaced', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.drop(code: 1001, reason: 'replaced');
    await pumpEventQueue();

    expect(
      bloc.state,
      isA<Failed>().having(
        (s) => s.error,
        'error',
        isA<ProtocolErrorException>().having((e) => e.code, 'code', 'replaced'),
      ),
    );
  });

  test('a lost socket fails with a connection error that retries', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();
    connection.drop();
    await pumpEventQueue();

    final failed = bloc.state as Failed;
    expect(failed.error, isA<ConnectionException>());
    expect(failed.retry, const FindPressed());

    bloc.add(failed.retry!);
    await pumpEventQueue();
    expect(connection.sent, [const protocol.Find(), const protocol.Find()]);
  });

  test('a refused upgrade fails with the error of the server', () async {
    final refused = _SlowConnection();
    bloc = createBloc(refused);

    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();
    refused.opened.completeError(
      const UnauthorizedException(401, 'unauthorized'),
    );
    await pumpEventQueue();

    expect(
      bloc.state,
      Failed(
        const UnauthorizedException(401, 'unauthorized'),
        retry: InvitePressed(_friend),
      ),
    );
  });

  test('cancel while connecting is not followed by find', () async {
    final slow = _SlowConnection();
    bloc = createBloc(slow);

    bloc.add(const FindPressed());
    await pumpEventQueue();
    bloc.add(const CancelPressed());
    await pumpEventQueue();
    slow.opened.complete();
    await pumpEventQueue();

    expect(bloc.state, const Idle());
    expect(slow.sent, isEmpty);
  });

  test('closing while queued cancels and closes the connection', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    await bloc.close();
    // A match that crossed the cancel ends with the socket on the server
    connection.receive(_match);
    await pumpEventQueue();

    expect(states.whereType<Starting>(), isEmpty);
    expect(connection.sent, [const protocol.Find(), const protocol.Cancel()]);
    expect(connection.isConnected, isFalse);
  });

  test('invite while queued leaves the queue first', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();

    expect(bloc.state, Inviting(_friend));
    expect(connection.sent, [
      const protocol.Find(),
      const protocol.Cancel(),
      const protocol.Invite(2),
    ]);
  });

  test('an accepted invitation starts the game of its match', () async {
    bloc.add(const ReplyToInvite(2, true));
    await pumpEventQueue();
    connection.receive(_match);
    await pumpEventQueue();

    expect(states, [const Connecting(), isA<Starting>(), const Idle()]);
    expect(connection.sent, [const protocol.InviteReply(2, accept: true)]);
  });

  test('an answer to a withdrawn invitation finishes with expired', () async {
    bloc.add(const ReplyToInvite(3, true));
    await pumpEventQueue();
    connection.receive(
      const protocol.InviteStatus(3, protocol.InviteStatusKind.expired),
    );
    await pumpEventQueue();

    expect(
      bloc.state,
      const InviteFinished(null, protocol.InviteStatusKind.expired),
    );
  });

  test('invalid_state to an accepted invitation ends the request', () async {
    bloc.add(const ReplyToInvite(2, true));
    await pumpEventQueue();
    connection.receive(
      const protocol.ProtocolError(protocol.ProtocolError.invalidState),
    );
    await pumpEventQueue();

    expect(bloc.state, const InviteReplyRejected());
    expect(connection.sent, [const protocol.InviteReply(2, accept: true)]);
  });

  test('a declined invitation does not end the search that runs', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    bloc.add(const ReplyToInvite(3, false));
    await pumpEventQueue();

    expect(bloc.state, Queued(_now));
    expect(connection.sent, [
      const protocol.Find(),
      const protocol.InviteReply(3, accept: false),
    ]);
  });

  test('a declined invitation is answered and stays idle', () async {
    bloc.add(const ReplyToInvite(3, false));
    await pumpEventQueue();

    expect(bloc.state, const Idle());
    expect(connection.sent, [const protocol.InviteReply(3, accept: false)]);
  });

  test(
    'a match that crossed the cancel of a find is left while inviting',
    () async {
      bloc.add(const FindPressed());
      await pumpEventQueue();
      connection.receive(const protocol.Queued());
      await pumpEventQueue();
      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      connection
        ..receive(const protocol.Queued())
        ..receive(
          const protocol.Match(
            gameId: 6,
            opponent: protocol.MatchOpponent(
              id: 9,
              name: 'Бот',
              friendship: Friendship.none,
            ),
            youStart: true,
            moveTimeSec: 30,
          ),
        );
      await pumpEventQueue();

      expect(states.whereType<Starting>(), isEmpty);
      expect(bloc.state, Inviting(_friend));
      expect(connection.sent, [
        const protocol.Find(),
        const protocol.Cancel(),
        const protocol.Invite(2),
        const protocol.Leave(),
      ]);

      connection.receive(_match);
      await pumpEventQueue();
      expect(states.whereType<Starting>(), hasLength(1));
    },
  );

  test(
    'the status of an earlier invitation does not end the current one',
    () async {
      final other = LpsUser(
        id: 3,
        name: 'Анна',
        provider: 'native',
        lastSeenAt: DateTime(2026),
      );
      bloc.add(InvitePressed(other));
      await pumpEventQueue();
      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      connection.receive(
        const protocol.InviteStatus(3, protocol.InviteStatusKind.declined),
      );
      await pumpEventQueue();

      expect(bloc.state, Inviting(_friend));
    },
  );

  test('a second press for the friend being invited sends nothing', () async {
    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();
    bloc.add(InvitePressed(_friend));
    await pumpEventQueue();

    expect(bloc.state, Inviting(_friend));
    expect(connection.sent, [const protocol.Invite(2)]);
  });

  test('a game that no screen took is left on close', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(_match);
    await pumpEventQueue();
    expect(states.whereType<Starting>(), hasLength(1));

    await bloc.close();

    expect(connection.sent, [const protocol.Find(), const protocol.Leave()]);
  });

  test('a game that the game screen took survives the close', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(_match);
    await pumpEventQueue();
    states
        .whereType<Starting>()
        .single
        .config
        .externalEventSource!(_FakeSession())
        .listen((_) {});

    await bloc.close();

    expect(connection.sent, [const protocol.Find()]);
    expect(connection.isConnected, isTrue);
  });

  test('close keeps the connection of a game of another client', () async {
    final other = RemoteGameClient(connection, isLocal: false);
    await other.find();
    other.configFor(_match);

    await bloc.close();
    await pumpEventQueue();

    expect(connection.isConnected, isTrue);
  });

  test('the background cancels the search and closes the connection', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(const protocol.Queued());
    await pumpEventQueue();

    bloc.add(const AppPaused());
    await pumpEventQueue();

    expect(bloc.state, const Idle());
    expect(connection.sent, [const protocol.Find(), const protocol.Cancel()]);
    expect(connection.isConnected, isFalse);

    // The next search opens the connection again
    bloc.add(const FindPressed());
    await pumpEventQueue();
    expect(connection.isConnected, isTrue);
    expect(connection.sent.last, const protocol.Find());
  });

  test('the background keeps the connection of a running game', () async {
    bloc.add(const FindPressed());
    await pumpEventQueue();
    connection.receive(_match);
    await pumpEventQueue();
    states
        .whereType<Starting>()
        .single
        .config
        .externalEventSource!(_FakeSession())
        .listen((_) {});

    bloc.add(const AppPaused());
    await pumpEventQueue();

    expect(connection.isConnected, isTrue);
  });

  test(
    'the background keeps the connection of a game of another client',
    () async {
      final other = RemoteGameClient(connection, isLocal: false);
      await other.find();
      other.configFor(_match);

      bloc.add(const AppPaused());
      await pumpEventQueue();

      expect(connection.isConnected, isTrue);
      expect(connection.sent, [const protocol.Find()]);
    },
  );

  group('route', () {
    const classicPlayer = protocol.WaitingPlayer(
      id: 7,
      name: 'Дмитрий',
      variant: GameVariant.classic,
    );

    WaitingRoomBloc routeBloc({List<String> features = const ['route']}) {
      connection.serverFeatures = features;
      bloc = WaitingRoomBloc(
        RemoteGameClient(connection, isLocal: false),
        clock: () => _now,
        variant: GameVariant.route,
      )..stream.listen(states.add);

      return bloc;
    }

    Future<void> queue() async {
      bloc.add(const FindPressed());
      await pumpEventQueue();
      connection.receive(const protocol.Queued());
      await pumpEventQueue();
    }

    test('find asks for the variant of the bloc', () async {
      routeBloc();
      await queue();

      expect(connection.sent, [
        const protocol.Find(variant: GameVariant.route),
      ]);
      expect(states, [
        const Connecting(GameVariant.route),
        Queued(_now, variant: GameVariant.route),
      ]);
    });

    test('find names the variant it is given and the bloc keeps it', () async {
      bloc.add(const FindPressed(variant: GameVariant.route));
      connection.serverFeatures = const ['route'];
      await pumpEventQueue();

      expect(bloc.variant, GameVariant.route);
      expect(connection.sent, [
        const protocol.Find(variant: GameVariant.route),
      ]);
    });

    test('an invitation goes out in the variant of the bloc', () async {
      routeBloc();

      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      expect(connection.sent, [
        const protocol.Invite(2, variant: GameVariant.route),
      ]);
    });

    test('waiting shows the players of the other queues', () async {
      routeBloc();
      await queue();

      connection.receive(const protocol.Waiting([classicPlayer]));
      await pumpEventQueue();

      expect(
        bloc.state,
        Queued(
          _now,
          variant: GameVariant.route,
          waiting: const [classicPlayer],
        ),
      );
    });

    test('an empty waiting list removes the players', () async {
      routeBloc();
      await queue();
      connection
        ..receive(const protocol.Waiting([classicPlayer]))
        ..receive(const protocol.Waiting([]));
      await pumpEventQueue();

      expect(bloc.state, Queued(_now, variant: GameVariant.route));
    });

    test('waiting before the queue changes nothing', () async {
      routeBloc();
      bloc.add(const FindPressed());
      await pumpEventQueue();

      connection.receive(const protocol.Waiting([classicPlayer]));
      await pumpEventQueue();

      expect(bloc.state, const Connecting(GameVariant.route));
    });

    test('a pick in the queue finds again and keeps the timer', () async {
      routeBloc();
      await queue();
      connection.receive(const protocol.Waiting([classicPlayer]));
      await pumpEventQueue();

      bloc.add(const VariantPicked(GameVariant.classic));
      await pumpEventQueue();
      // The server says «queued» again for the new queue
      connection.receive(const protocol.Queued());
      await pumpEventQueue();

      expect(bloc.state, Queued(_now));
      expect(connection.sent, [
        const protocol.Find(variant: GameVariant.route),
        const protocol.Find(),
      ]);
      expect(states.whereType<Queued>().length, 3);
    });

    test('a pick keeps the time the search began', () async {
      var now = _now;
      connection.serverFeatures = const ['route'];
      bloc = WaitingRoomBloc(
        RemoteGameClient(connection, isLocal: false),
        clock: () => now,
        variant: GameVariant.route,
      );
      bloc.add(const FindPressed());
      await pumpEventQueue();
      connection.receive(const protocol.Queued());
      await pumpEventQueue();

      now = _now.add(const Duration(seconds: 40));
      bloc.add(const VariantPicked(GameVariant.classic));
      await pumpEventQueue();
      connection.receive(const protocol.Queued());
      await pumpEventQueue();

      expect((bloc.state as Queued).since, _now);
    });

    test('«Играть» finds in the variant of the waiting player', () async {
      routeBloc();
      await queue();
      connection.receive(const protocol.Waiting([classicPlayer]));
      await pumpEventQueue();

      bloc.add(VariantPicked(classicPlayer.variant));
      await pumpEventQueue();
      connection.receive(_match);
      await pumpEventQueue();

      expect(connection.sent.last, const protocol.Find());
      expect(states.whereType<Starting>(), hasLength(1));
    });

    test('invalid_state to the new find is ignored', () async {
      routeBloc();
      await queue();
      bloc.add(const VariantPicked(GameVariant.classic));
      await pumpEventQueue();

      connection.receive(
        const protocol.ProtocolError(protocol.ProtocolError.invalidState),
      );
      await pumpEventQueue();

      expect(bloc.state, Queued(_now));
    });

    test('picking the variant it has changes nothing', () async {
      routeBloc();
      await queue();

      bloc.add(const VariantPicked(GameVariant.route));
      await pumpEventQueue();

      expect(connection.sent, hasLength(1));
    });

    test('a pick while connecting changes the find that follows', () async {
      final slow = _SlowConnection()..serverFeatures = const ['route'];
      connection = slow;
      bloc = WaitingRoomBloc(
        RemoteGameClient(slow, isLocal: false),
        clock: () => _now,
        variant: GameVariant.route,
      )..stream.listen(states.add);

      bloc.add(const FindPressed());
      await pumpEventQueue();
      bloc.add(const VariantPicked(GameVariant.classic));
      await pumpEventQueue();
      slow.opened.complete();
      await pumpEventQueue();

      expect(slow.sent, [const protocol.Find()]);
      expect(bloc.state, const Connecting(GameVariant.classic));
    });

    test('a server without route is unavailable, nothing is sent', () async {
      routeBloc(features: const []);

      bloc.add(const FindPressed());
      await pumpEventQueue();

      expect(bloc.state, const RouteUnavailable());
      expect(bloc.routeUnavailable, isTrue);
      expect(connection.sent, isEmpty);
    });

    test('an invitation to a server without route is unavailable', () async {
      routeBloc(features: const []);

      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      expect(bloc.state, RouteUnavailable(retry: InvitePressed(_friend)));
      expect(connection.sent, isEmpty);
    });

    test('«Играть в классику» finds in the classic queue', () async {
      routeBloc(features: const []);
      bloc.add(const FindPressed());
      await pumpEventQueue();

      bloc.add(const FindPressed(variant: GameVariant.classic));
      await pumpEventQueue();

      expect(connection.sent, [const protocol.Find()]);
      expect(bloc.state, const Connecting());
    });

    test(
      'route cannot be picked once the server is known without it',
      () async {
        routeBloc(features: const []);
        bloc.add(const FindPressed());
        await pumpEventQueue();
        bloc.add(const FindPressed(variant: GameVariant.classic));
        await pumpEventQueue();
        connection.receive(const protocol.Queued());
        await pumpEventQueue();

        bloc.add(const VariantPicked(GameVariant.route));
        await pumpEventQueue();

        expect(bloc.variant, GameVariant.classic);
        expect(bloc.state, Queued(_now));
      },
    );

    test('after route turned out unavailable the same friend is invited '
        'in classic', () async {
      routeBloc(features: const []);
      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      expect(bloc.state, RouteUnavailable(retry: InvitePressed(_friend)));
      expect(bloc.variant, GameVariant.classic);

      // What the button of the card does
      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      expect(connection.sent, [const protocol.Invite(2)]);
      expect(bloc.state, Inviting(_friend));
    });

    test(
      'after route turned out unavailable a find asks for classic',
      () async {
        routeBloc(features: const []);
        bloc.add(const FindPressed());
        await pumpEventQueue();

        bloc.add(const FindPressed());
        await pumpEventQueue();

        expect(connection.sent, [const protocol.Find()]);
        expect(bloc.state, const Connecting());
      },
    );

    test(
      'a find that went out before a pick is repeated when queued',
      () async {
        routeBloc();
        bloc.add(const FindPressed());
        await pumpEventQueue();
        // The server has the find of route, the player picks classic
        bloc.add(const VariantPicked(GameVariant.classic));
        await pumpEventQueue();

        connection.receive(const protocol.Queued());
        await pumpEventQueue();

        expect(connection.sent, [
          const protocol.Find(variant: GameVariant.route),
          const protocol.Find(),
        ]);
        expect(bloc.state, Queued(_now));
      },
    );

    test('«Играть» of a waiting player is for one game only', () async {
      routeBloc();
      await queue();
      connection.receive(const protocol.Waiting([classicPlayer]));
      await pumpEventQueue();

      bloc.add(const VariantPicked(GameVariant.classic, once: true));
      await pumpEventQueue();
      expect(bloc.variant, GameVariant.classic);
      connection.receive(_match);
      await pumpEventQueue();

      expect(bloc.variant, GameVariant.route);
    });

    test('«Играть» of a waiting player is forgotten by a cancel', () async {
      routeBloc();
      await queue();

      bloc.add(const VariantPicked(GameVariant.classic, once: true));
      await pumpEventQueue();
      bloc.add(const CancelPressed());
      await pumpEventQueue();

      expect(bloc.variant, GameVariant.route);
    });

    test('an accepted invitation needs no route on the server', () async {
      routeBloc(features: const []);

      bloc.add(const ReplyToInvite(2, true));
      await pumpEventQueue();

      expect(connection.sent, [const protocol.InviteReply(2, accept: true)]);
    });

    test('a LAN client is never unavailable', () async {
      bloc = WaitingRoomBloc(
        RemoteGameClient(connection, isLocal: true),
        clock: () => _now,
        variant: GameVariant.route,
      )..stream.listen(states.add);

      bloc.add(const FindPressed());
      await pumpEventQueue();

      expect(connection.sent, [const protocol.Find()]);
    });

    test('the status outdated finishes the invitation', () async {
      routeBloc();
      bloc.add(InvitePressed(_friend));
      await pumpEventQueue();

      connection.receive(
        const protocol.InviteStatus(2, protocol.InviteStatusKind.outdated),
      );
      await pumpEventQueue();

      expect(
        bloc.state,
        InviteFinished(_friend, protocol.InviteStatusKind.outdated),
      );
    });

    test('a match of Route builds a game of Route', () async {
      routeBloc();
      await queue();

      connection.receive(
        const protocol.Match(
          gameId: 5,
          opponent: protocol.MatchOpponent(
            id: 2,
            name: 'Пётр',
            friendship: Friendship.none,
          ),
          youStart: true,
          moveTimeSec: 30,
          variant: GameVariant.route,
          movesPerPlayer: 15,
        ),
      );
      await pumpEventQueue();

      expect(
        states.whereType<Starting>().single.config.variant,
        GameVariant.route,
      );
    });
  });
}
