/// The rules a game is played by
enum GameVariant {
  /// The classic game of cities
  classic,

  /// The route: the players go from city to city and count the kilometres
  route;

  /// Returns the variant the protocol names [wire], [classic] when [wire] is
  /// `null`. Throws [FormatException] for an unknown name.
  static GameVariant fromWire(String? wire) => wire == null
      ? classic
      : values.firstWhere(
          (value) => value.name == wire,
          orElse: () => throw FormatException('Unknown variant "$wire"'),
        );
}
