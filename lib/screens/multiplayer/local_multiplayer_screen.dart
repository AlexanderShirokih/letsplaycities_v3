import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:get_it/get_it.dart';
import 'package:lets_play_cities/app_config.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/base/platform/device_name.dart';
import 'package:lets_play_cities/base/preferences.dart';
import 'package:lets_play_cities/base/remote/bloc/local_multiplayer_bloc.dart';
import 'package:lets_play_cities/i18n/strings.g.dart';
import 'package:lets_play_cities/remote/account_manager.dart';
import 'package:lets_play_cities/remote/auth/token_store.dart';
import 'package:lets_play_cities/remote/client/api_dio.dart';
import 'package:lets_play_cities/remote/game_connection.dart';
import 'package:lets_play_cities/remote/remote_host.dart';
import 'package:lets_play_cities/remote/server/server_game_controller.dart';
import 'package:lets_play_cities/screens/common/design/design.dart';
import 'package:lets_play_cities/screens/common/variant_badge.dart';
import 'package:lets_play_cities/screens/multiplayer/lan_scope.dart';
import 'package:lets_play_cities/screens/online/dictionary_check.dart';
import 'package:lets_play_cities/screens/online/game_waiting_room_screen.dart';
import 'package:lets_play_cities/utils/error_logger.dart';

import 'searching_hosts_screen.dart';

/// How long a room waits for the pack check, so that a slow network does not
/// hold the host
const _checkTimeout = Duration(seconds: 4);

/// Waiting room for local multiplayer games
class LocalMultiplayerScreen extends StatelessWidget {
  /// Looks for a newer dictionary pack before a room is created or joined, so
  /// that the game plays on it; by default the updater of the app does
  final Future<void> Function()? checkDictionary;

  const LocalMultiplayerScreen({
    super.key,
    @visibleForTesting this.checkDictionary,
  });

  /// Crates navigation route to show [LocalMultiplayerScreen]
  static Route createNavigationRoute(BuildContext context) => MaterialPageRoute(
    builder: (_) => LocalMultiplayerScreen(),
    settings: RouteSettings(name: 'multiplayer'),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = AppColors.of(context);
    final getIt = GetIt.instance;

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: BlocProvider(
          create: (_) => LocalMultiplayerBloc(
            server: getIt.get<ServerGameController>(),
            errorLogger: getIt.get<ErrorLogger>(),
            accountManager: getIt.get<AccountManager>(),
            preferences: getIt.get<GamePreferences>(),
            defaultPlayerName: t.players.player,
          ),
          child: BlocConsumer<LocalMultiplayerBloc, LocalMultiplayerState>(
            builder: (context, state) => Column(
              children: [
                AppScreenHeader(
                  title: t.multiplayer.wifiTitle,
                  onBack: () => Navigator.of(context).maybePop(),
                ),
                Expanded(
                  child: _ActionsView(
                    isStarting: state is LocalMultiplayerStartingServer,
                    checkDictionary: () =>
                        checkDictionaryInBackground(checkDictionary)
                            .timeout(_checkTimeout, onTimeout: () {}),
                  ),
                ),
              ],
            ),
            listener: (context, state) {
              if (state is LocalMultiplayerStartGame) {
                final getIt = GetIt.instance;
                final bloc = context.read<LocalMultiplayerBloc>();
                pushLanGameScope(getIt, state);

                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GameWaitingRoomScreenStandalone(
                      isLocal: true,
                      hostVariant: state.hostVariant,
                    ),
                  ),
                ).then((_) async {
                  // Closes the game socket of this device first
                  await getIt.popScope();
                  if (!bloc.isClosed) {
                    bloc.add(const LocalMultiplayerGameLeft());
                  }
                });
              } else if (state is LocalMultiplayerNoWifiState) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(t.multiplayer.reconnectWifi)),
                );
              } else if (state is LocalMultiplayerErrorState) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(t.multiplayer.error)));
              }
            },
          ),
        ),
      ),
    );
  }
}

/// Pushes the [getIt] scope of the LAN game that [game] starts, named
/// [lanGameScopeName]. Inside it the unnamed [AppConfig] is the LAN host and
/// the [GameConnection] goes there without a token, saying the name of the
/// player that [game] carries. The LAN host has no REST: the REST clients stay on the main
/// server, and the [Dio] of the scope never carries the main token.
@visibleForTesting
void pushLanGameScope(GetIt getIt, LocalMultiplayerStartGame game) {
  final mainConfig = getIt.get<AppConfig>();
  final logger = getIt.get<ErrorLogger>();

  getIt
    ..pushNewScope(scopeName: lanGameScopeName)
    ..registerSingleton<AppConfig>(game.config)
    // Read by the dictionary updater of the game screen
    ..registerFactory<Dio>(
      () => createApiDio(mainConfig, MemoryTokenStore(), onError: logger.error),
    )
    ..registerSingleton<GameConnection>(
      GameConnection.forApp(
        url: game.config.gameSocketUrl,
        headers: () async => const {},
        playerName: () => game.playerName,
        logger: logger,
      ),
      dispose: (connection) => connection.close(),
    );
}

/// Name of this device, `null` when it is not known
String? _deviceName() {
  try {
    return DeviceNameService.instance.deviceName;
  } catch (_) {
    return null;
  }
}

/// `create game` (or the waiting card instead of it) and `join` cards
class _ActionsView extends StatefulWidget {
  final bool isStarting;

  /// Looks for a newer dictionary pack, so that the host and the guests of a
  /// room play on one
  final Future<void> Function() checkDictionary;

  const _ActionsView({required this.isStarting, required this.checkDictionary});

  @override
  State<_ActionsView> createState() => _ActionsViewState();
}

class _ActionsViewState extends State<_ActionsView> {
  /// The pack check of a tap is running; another tap waits for it
  bool _checking = false;

  bool get isStarting => widget.isStarting;

  /// Runs [action] after the pack check, once at a time
  Future<void> _afterCheck(void Function() action) async {
    if (_checking) return;

    _checking = true;
    try {
      await widget.checkDictionary();
    } finally {
      _checking = false;
    }
    if (mounted) action();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = AppColors.of(context);
    final bloc = context.read<LocalMultiplayerBloc>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      children: [
        if (isStarting)
          _WaitingCard(
            deviceName: _deviceName(),
            variant: GetIt.instance.get<GamePreferences>().gameVariant,
          )
        else
          _ActionCard(
            color: c.orange,
            foreground: AppColors.light.ink,
            title: t.multiplayer.createGame,
            illustration: AppGlyph.phone,
            action: AppGlyph.plus,
            onTap: () =>
                _afterCheck(() => bloc.add(const LocalMultiplayerCreate())),
          ),
        const SizedBox(height: 16),
        _ActionCard(
          color: c.violet,
          foreground: AppColors.light.surface,
          title: t.multiplayer.join,
          illustration: AppGlyph.search,
          action: AppGlyph.back,
          flipAction: true,
          onTap: () =>
              Navigator.push<RemoteHost?>(
                context,
                MaterialPageRoute(builder: (_) => SearchingHostsScreen()),
              ).then((selectedHost) {
                if (selectedHost != null && context.mounted) {
                  _afterCheck(
                    () => bloc.add(LocalMultiplayerConnect(selectedHost)),
                  );
                }
              }),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(AppGlyph.wifi, size: 18, color: c.inkSoft),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                t.multiplayer.sameWifi,
                style: AppText.caption.copyWith(color: c.inkSoft, fontSize: 14),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Large colored card in a hard shadow
class _CardFrame extends StatelessWidget {
  final Color color;
  final Widget child;

  const _CardFrame({required this.color, required this.child});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);

    return Container(
      constraints: const BoxConstraints(minHeight: 200),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(color: c.shadow.withAlpha(56), offset: const Offset(0, 5)),
        ],
      ),
      child: child,
    );
  }
}

class _ActionCard extends StatelessWidget {
  final Color color;
  final Color foreground;
  final String title;
  final AppGlyph illustration;
  final AppGlyph action;
  final bool flipAction;
  final VoidCallback onTap;

  const _ActionCard({
    required this.color,
    required this.foreground,
    required this.title,
    required this.illustration,
    required this.action,
    required this.onTap,
    this.flipAction = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget actionIcon = AppIcon(action, color: AppColors.light.ink);
    if (flipAction) {
      actionIcon = Transform.flip(flipX: true, child: actionIcon);
    }

    return Semantics(
      button: true,
      label: title,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: _CardFrame(
          color: color,
          child: Stack(
            children: [
              Positioned(
                right: 0,
                bottom: 0,
                child: AppIcon(
                  illustration,
                  size: 110,
                  strokeWidth: 2,
                  color: foreground.withAlpha(90),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    title,
                    style: AppText.title.copyWith(
                      color: foreground,
                      fontSize: 21,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: AppColors.light.surface,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    alignment: Alignment.center,
                    child: actionIcon,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shown while the server starts: the host is visible nearby
class _WaitingCard extends StatelessWidget {
  final String? deviceName;

  /// The rules the host plays
  final GameVariant variant;

  const _WaitingCard({required this.deviceName, required this.variant});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final ink = AppColors.light.ink;
    final text = AppText.body.copyWith(color: ink, fontSize: 15);

    return _CardFrame(
      color: AppColors.of(context).orange,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t.multiplayer.visibleNearby,
                style: AppText.title.copyWith(
                  color: ink,
                  fontSize: 21,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              VariantModeLine(variant: variant, color: ink),
              if (deviceName != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    AppIcon(AppGlyph.phone, size: 18, color: ink),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        t.multiplayer.deviceMode(device: deviceName!),
                        style: text,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
          Row(
            children: [
              SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: ink,
                  backgroundColor: ink.withAlpha(76),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(t.multiplayer.waitingOpponent, style: text)),
              const SizedBox(width: 8),
              AppButton(
                label: t.multiplayer.cancelCreate,
                kind: AppButtonKind.secondary,
                onPressed: () => context.read<LocalMultiplayerBloc>().add(
                  const LocalMultiplayerCancel(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
