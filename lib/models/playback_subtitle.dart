/// One external subtitle track handed to the existing Wave player.
class PlaybackSubtitle {
  final String label;
  final String url;
  final String format;
  final Map<String, String> headers;

  const PlaybackSubtitle({
    required this.label,
    required this.url,
    this.format = 'vtt',
    this.headers = const {},
  });

  bool get isKurdish => label.toLowerCase().contains('kurd');
}
