enum PlayerStyle {
  inutilMusic,
  appleMusic,
  classicVinyl,
  spotifyMusic;

  String get code => switch (this) {
    PlayerStyle.inutilMusic => 'inutilMusic',
    PlayerStyle.appleMusic => 'appleMusic',
    PlayerStyle.classicVinyl => 'classicVinyl',
    PlayerStyle.spotifyMusic => 'spotifyMusic',
  };

  static PlayerStyle fromCode(String? code) {
    return switch (code) {
      'inutilMusic' => PlayerStyle.inutilMusic,
      'appleMusic' => PlayerStyle.appleMusic,
      'classicVinyl' => PlayerStyle.classicVinyl,
      'spotifyMusic' => PlayerStyle.spotifyMusic,
      _ => defaultPlayerStyle,
    };
  }
}

// Default visual player style (matching Cesar's tuned Honor reference config).
const defaultPlayerStyle = PlayerStyle.spotifyMusic;
