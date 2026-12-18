import '../../../models/playback_subtitle.dart';

/// Resolved playable stream for KurdFilm content.
class KurdFilmPlaybackResult {
  final String streamUrl;
  final Map<String, String> headers;
  final String? subtitleUrl;
  final List<PlaybackSubtitle> subtitles;
  final DateTime? expiresAt;
  final String? providerId;
  final String streamType;

  const KurdFilmPlaybackResult({
    required this.streamUrl,
    required this.headers,
    this.subtitleUrl,
    this.subtitles = const [],
    this.expiresAt,
    this.providerId,
    this.streamType = 'hls',
  });

  bool get isExpired {
    if (expiresAt == null) return false;
    return DateTime.now().toUtc().isAfter(expiresAt!.toUtc());
  }
}

enum KurdFilmPlaybackErrorCode {
  network,
  timeout,
  notFound,
  authRequired,
  noStream,
  unsupported,
  serverUnavailable,
  expired,
  unknown,
}

class KurdFilmPlaybackException implements Exception {
  final KurdFilmPlaybackErrorCode code;
  final String message;

  const KurdFilmPlaybackException(this.code, this.message);

  @override
  String toString() => message;

  String get userMessage {
    switch (code) {
      case KurdFilmPlaybackErrorCode.authRequired:
        return 'KurdFilm requires authentication for this title.';
      case KurdFilmPlaybackErrorCode.notFound:
      case KurdFilmPlaybackErrorCode.noStream:
        return 'No playable stream found for this title.';
      case KurdFilmPlaybackErrorCode.expired:
        return 'Stream expired. Please try playing again.';
      case KurdFilmPlaybackErrorCode.timeout:
        return 'KurdFilm request timed out. Check your connection.';
      case KurdFilmPlaybackErrorCode.serverUnavailable:
      case KurdFilmPlaybackErrorCode.network:
        return 'KurdFilm is temporarily unavailable.';
      case KurdFilmPlaybackErrorCode.unsupported:
        return 'This KurdFilm stream format is not supported.';
      case KurdFilmPlaybackErrorCode.unknown:
        return message.isNotEmpty
            ? message
            : 'Unable to start KurdFilm playback.';
    }
  }
}
