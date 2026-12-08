import 'package:flutter/material.dart';
import 'package:lets_play_cities/base/game/game_variant.dart';
import 'package:lets_play_cities/base/remote/bloc/waiting_room_bloc.dart';
import 'package:lets_play_cities/screens/common/authentication_view.dart';
import 'package:lets_play_cities/screens/online/online_home_screen.dart';

/// Signs the user in if needed and shows [OnlineHomeScreen]
class OnlineGameMasterScreen extends StatelessWidget {
  /// Added as soon as «Онлайн» opens, e.g. the accepted invitation of a push
  final WaitingRoomEvent? initialEvent;

  /// The rules «Онлайн» starts with, e.g. the choice on the main screen; the
  /// stored choice when not set
  final GameVariant? variant;

  const OnlineGameMasterScreen({super.key, this.initialEvent, this.variant});

  /// Creates navigation route to new instance of [OnlineGameMasterScreen]
  static Route createNavigationRoute({
    WaitingRoomEvent? initialEvent,
    GameVariant? variant,
  }) => MaterialPageRoute(
    builder: (_) =>
        OnlineGameMasterScreen(initialEvent: initialEvent, variant: variant),
  );

  @override
  Widget build(BuildContext context) => AuthenticationView(
    onLoggedIn: (_) =>
        OnlineHomeScreen(initialEvent: initialEvent, variant: variant),
  );
}
