class WaveMusicLyricLine {
  final Duration at;
  final String text;
  const WaveMusicLyricLine({required this.at, required this.text});
}

class WaveMusicLyrics {
  final String trackId;
  final String? plain;
  final List<WaveMusicLyricLine> synced;
  /// Official lyric duration from LRCLIB (ms), used to align with playback.
  final int sourceDurationMs;

  const WaveMusicLyrics({
    required this.trackId,
    this.plain,
    this.synced = const [],
    this.sourceDurationMs = 0,
  });

  bool get isEmpty =>
      (plain == null || plain!.trim().isEmpty) && synced.isEmpty;
  bool get isSynced => synced.isNotEmpty;
}
