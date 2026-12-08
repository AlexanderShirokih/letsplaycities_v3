import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/remote/protocol/game_message_codec.dart';
import 'package:lets_play_cities/remote/protocol/game_messages.dart';

const _codec = GameMessageCodec();

String _fixture(String name) =>
    File('test/remote/protocol/$name.json').readAsStringSync();

void main() {
  group('codec round-trips every testdata json', () {
    final files = Directory('test/remote/protocol')
        .listSync()
        .whereType<File>()
        .map((file) => file.uri.pathSegments.last)
        .where((name) => name.endsWith('.json'))
        .map((name) => name.substring(0, name.length - '.json'.length))
        .toList();

    test('every fixture is covered', () {
      expect(files, hasLength(24));
    });

    for (final name in files) {
      test(name, () {
        final text = _fixture(name);
        final isClient = name.startsWith('client-');

        final encoded = isClient
            ? _codec.encodeClient(_codec.decodeClient(text))
            : _codec.encodeServer(_codec.decodeServer(text));

        expect(jsonDecode(encoded), jsonDecode(text));
      });
    }
  });

  test('decodes the match fixture into typed fields', () {
    final message = _codec.decodeServer(_fixture('server-match'));

    expect(message, isA<Match>());
    final match = message as Match;
    expect(match.gameId, 58231);
    expect(match.opponent.name, 'Дмитрий');
    expect(match.opponent.avatarHash, isNull);
    expect(match.youStart, isTrue);
    expect(match.moveTimeSec, 92);
  });

  group('route extensions', () {
    test('hello says its features and find its variant', () {
      final hello = _codec.decodeClient(_fixture('client-hello-route'));
      final find = _codec.decodeClient(_fixture('client-find-route'));

      expect((hello as Hello).features, ['route']);
      expect(find, const Find(variant: GameVariant.route));
    });

    test('a classic hello, find and invite say nothing of Route', () {
      expect(
        jsonDecode(
          _codec.encodeClient(const Hello(protocol: 1, client: 'c', name: 'n')),
        ),
        {'type': 'hello', 'protocol': 1, 'client': 'c', 'name': 'n'},
      );
      expect(jsonDecode(_codec.encodeClient(const Find())), {'type': 'find'});
      expect(jsonDecode(_codec.encodeClient(const Invite(3))), {
        'type': 'invite',
        'userId': 3,
      });
      expect(
        jsonDecode(
          _codec.encodeClient(const Invite(3, variant: GameVariant.route)),
        ),
        {'type': 'invite', 'userId': 3, 'variant': 'route'},
      );
    });

    test('the welcome without features is an old server', () {
      final welcome = _codec.decodeServer(_fixture('server-welcome'));
      final route = _codec.decodeServer(_fixture('server-welcome-route'));

      expect((welcome as Welcome).features, isEmpty);
      expect((route as Welcome).features, ['route']);
    });

    test('waiting lists the players of the other variants', () {
      final waiting = _codec.decodeServer(_fixture('server-waiting'));

      expect(
        waiting,
        const Waiting([
          WaitingPlayer(
            id: 12408,
            name: 'Дмитрий',
            variant: GameVariant.classic,
          ),
        ]),
      );
    });

    test('a match with a move count that is not positive uses the default', () {
      final json = jsonDecode(_fixture('server-match-route')) as Map;

      for (final bad in [0, -3]) {
        final match = _codec.decodeServer(
          jsonEncode({...json, 'movesPerPlayer': bad}),
        );

        expect((match as Match).movesPerPlayer, isNull);
      }
    });

    test('match, word and skip of Route', () {
      final match = _codec.decodeServer(_fixture('server-match-route'));
      final word = _codec.decodeServer(_fixture('server-word-route'));
      final skip = _codec.decodeServer(_fixture('server-skip'));

      expect((match as Match).variant, GameVariant.route);
      expect(match.movesPerPlayer, 15);
      expect(
        (_codec.decodeServer(_fixture('server-match')) as Match).variant,
        GameVariant.classic,
      );
      expect((word as WordResultMsg).km, 634);
      expect(skip, const SkipMsg(12408));
    });

    test('gameOver of Route carries the kilometres', () {
      final over =
          _codec.decodeServer(_fixture('server-gameOver-route')) as GameOver;

      expect(over.reason, GameOverReason.routeCompleted);
      expect(over.loser, 12408);
      expect(over.km, {12408: 9120, 14397: 11350});
    });

    test('inviteStatus outdated', () {
      expect(
        _codec.decodeServer(
          '{"type":"inviteStatus","userId":1,"status":"outdated"}',
        ),
        const InviteStatus(1, InviteStatusKind.outdated),
      );
    });

    test('an unknown variant is a bad message', () {
      expect(
        () => _codec.decodeClient('{"type":"find","variant":"nope"}'),
        throwsFormatException,
      );
    });
  });

  test('unknown type throws FormatException', () {
    expect(() => _codec.decodeServer('{"type":"nope"}'), throwsFormatException);
    expect(() => _codec.decodeClient('{"type":"nope"}'), throwsFormatException);
  });

  test('a message of a wrong shape throws FormatException', () {
    expect(() => _codec.decodeServer('[]'), throwsFormatException);
    expect(() => _codec.decodeServer('not json'), throwsFormatException);
    expect(
      () => _codec.decodeServer('{"type":"word","by":"x"}'),
      throwsFormatException,
    );
    expect(
      () => _codec.decodeServer(
        '{"type":"inviteStatus","userId":1,"status":"nope"}',
      ),
      throwsFormatException,
    );
  });
}
