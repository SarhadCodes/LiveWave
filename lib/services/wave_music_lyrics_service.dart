import '../models/wave_music_lyrics.dart';
import '../models/wave_music_track.dart';
import 'wave_music_cache.dart';
import 'wave_music_http.dart';

/// Public LRCLIB lyrics API. No scraping, no invented text.
class WaveMusicLyricsService {
  WaveMusicLyricsService({WaveMusicHttp? http, WaveMusicCache? cache})
      : _http = http ?? WaveMusicHttp(),
        _cache = cache ?? WaveMusicCache.instance;

  static final instance = WaveMusicLyricsService();

  final WaveMusicHttp _http;
  final WaveMusicCache _cache;

  Future<WaveMusicLyrics> getLyrics(WaveMusicTrack track) async {
    final key =
        'lyrics:v2:${track.id}:${track.durationMs}:${_cleanTitle(track.title)}:${_cleanArtist(track.artist)}';
    final cached = _cache.get<WaveMusicLyrics>(key);
    if (cached != null) return cached;

    if (track.title.trim().isEmpty || track.artist.trim().isEmpty) {
      return WaveMusicLyrics(trackId: track.id);
    }

    try {
      var json = await _fetchExact(track);
      if (json.isEmpty || !_hasSyncedOrPlain(json)) {
        json = await _fetchBestSearch(track);
      }
      final lyrics = _parse(track.id, json);
      _cache.set(key, lyrics, ttl: const Duration(hours: 12));
      return lyrics;
    } catch (_) {
      return WaveMusicLyrics(trackId: track.id);
    }
  }

  Future<Map<String, dynamic>> _fetchExact(WaveMusicTrack track) async {
    final params = <String, String>{
      'artist_name': _cleanArtist(track.artist),
      'track_name': _cleanTitle(track.title),
    };
    if (track.album.trim().isNotEmpty) {
      params['album_name'] = track.album.trim();
    }
    if (track.durationMs > 0) {
      params['duration'] = (track.durationMs / 1000).round().toString();
    }
    final uri = Uri.https('lrclib.net', '/api/get', params);
    return _http.getJson(uri, retries: 1);
  }

  Future<Map<String, dynamic>> _fetchBestSearch(WaveMusicTrack track) async {
    final uri = Uri.https('lrclib.net', '/api/search', {
      'track_name': _cleanTitle(track.title),
      'artist_name': _cleanArtist(track.artist),
    });
    final raw = await _http.getJson(uri, retries: 1);
    final list = raw['data'];
    if (list is! List || list.isEmpty) return const {};

    Map<String, dynamic>? best;
    var bestScore = -1.0;
    final wantSec =
        track.durationMs > 0 ? track.durationMs / 1000.0 : 0.0;

    for (final item in list) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if (!_hasSyncedOrPlain(map)) continue;
      final dur = (map['duration'] as num?)?.toDouble() ?? 0;
      final name = (map['trackName'] ?? map['name'] ?? '').toString().toLowerCase();
      final artist = (map['artistName'] ?? '').toString().toLowerCase();
      final titleQ = _cleanTitle(track.title).toLowerCase();
      final artistQ = _cleanArtist(track.artist).toLowerCase();

      var score = 0.0;
      if (name == titleQ) {
        score += 5;
      } else if (name.contains(titleQ) || titleQ.contains(name)) {
        score += 2;
      }
      if (artist.contains(artistQ) || artistQ.contains(artist.split(',').first.trim())) {
        score += 3;
      }
      if (wantSec > 0 && dur > 0) {
        final delta = (dur - wantSec).abs();
        score += (30 - delta).clamp(0, 30) / 6; // prefer close duration
      }
      if ((map['syncedLyrics']?.toString() ?? '').trim().isNotEmpty) {
        score += 2;
      }
      if (score > bestScore) {
        bestScore = score;
        best = map;
      }
    }
    return best ?? const {};
  }

  bool _hasSyncedOrPlain(Map<String, dynamic> json) {
    final synced = json['syncedLyrics']?.toString().trim() ?? '';
    final plain = json['plainLyrics']?.toString().trim() ?? '';
    return synced.isNotEmpty || plain.isNotEmpty;
  }

  String _cleanTitle(String title) {
    return title
        .replaceAll(
          RegExp(
            r'\s*[\(\[]\s*(official\s*)?(music\s*)?(video|audio|lyric[s]?|visualizer|hd|4k|remaster(ed)?|feat\.?.*|ft\.?.*)\s*[\)\]]',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'\s*\(.*\)\s*$'), '')
        .replaceAll(RegExp(r'\s*\[.*\]\s*$'), '')
        .trim();
  }

  String _cleanArtist(String artist) {
    return artist.split(RegExp(r'[,&|/]')).first.trim();
  }

  WaveMusicLyrics _parse(String trackId, Map<String, dynamic> json) {
    if (json.isEmpty || json['statusCode'] == 404) {
      return WaveMusicLyrics(trackId: trackId);
    }
    final plain = json['plainLyrics']?.toString();
    final syncedRaw = json['syncedLyrics']?.toString();
    final durationSec = (json['duration'] as num?)?.toDouble() ?? 0;
    return WaveMusicLyrics(
      trackId: trackId,
      plain: (plain != null && plain.trim().isNotEmpty) ? plain.trim() : null,
      synced: _parseLrc(syncedRaw),
      sourceDurationMs: (durationSec * 1000).round(),
    );
  }

  List<WaveMusicLyricLine> _parseLrc(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final lines = <WaveMusicLyricLine>[];
    final tagRe = RegExp(r'\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]');
    for (final rawLine in raw.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final tags = tagRe.allMatches(line).toList();
      if (tags.isEmpty) continue;
      final text = line.replaceAll(tagRe, '').trim();
      if (text.isEmpty) continue;
      for (final match in tags) {
        final minutes = int.tryParse(match.group(1) ?? '') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '') ?? 0;
        final frac = match.group(3);
        final ms = _fractionToMs(frac);
        lines.add(
          WaveMusicLyricLine(
            at: Duration(minutes: minutes, seconds: seconds, milliseconds: ms),
            text: text,
          ),
        );
      }
    }
    lines.sort((a, b) => a.at.compareTo(b.at));
    return lines;
  }

  /// LRC fractions are usually centiseconds (2 digits) or milliseconds (3).
  int _fractionToMs(String? fraction) {
    if (fraction == null || fraction.isEmpty) return 0;
    if (fraction.length <= 2) {
      final centis = int.tryParse(fraction) ?? 0;
      return centis * 10;
    }
    final padded = fraction.padRight(3, '0').substring(0, 3);
    return int.tryParse(padded) ?? 0;
  }
}
