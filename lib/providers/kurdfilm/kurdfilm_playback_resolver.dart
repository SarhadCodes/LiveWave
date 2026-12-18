import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../models/playback_subtitle.dart';
import 'kurdfilm_provider.dart';
import 'models/kurdfilm_playback_result.dart';

/// Resolves KurdFilm movies/episodes to ExoPlayer-ready HLS URLs.
///
/// Flow (from live API / embed player):
/// 1. `GET app.kurdfilm.krd/api/movies|{tvshows}/{id}` → embed metadata + optional VTT
/// 2. `GET {embedHost}/player/movie|{tv}/{tmdb}...` → `{sources, subtitles, expiresAt}`
/// 3. Prefer proxied HLS (`/v1/proxy`); skip `self-encrypt` (needs browser link).
class KurdFilmPlaybackResolver {
  KurdFilmPlaybackResolver({
    http.Client? client,
    this.apiBaseUrl = KurdFilmProvider.baseUrl,
    this.siteOrigin = KurdFilmProvider.siteOrigin,
    this.requestTimeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final String apiBaseUrl;
  final String siteOrigin;
  final Duration requestTimeout;

  /// Embed player host discovered from KurdFilm `servers` / `embed_url`.
  static const String defaultEmbedHost = 'https://2plus2isequalto1.by';

  static Map<String, String> get apiHeaders => KurdFilmProvider.defaultHeaders;

  static Map<String, String> playbackHeadersFor(String streamUrl) {
    final uri = Uri.tryParse(streamUrl);
    final origin = uri == null
        ? defaultEmbedHost
        : '${uri.scheme}://${uri.host}';
    return {
      'User-Agent': KurdFilmProvider.userAgent,
      'Referer': '$origin/',
      'Origin': origin,
      'Accept': '*/*',
    };
  }

  Future<KurdFilmPlaybackResult> resolveMovie({
    String? kurdFilmId,
    int? tmdbId,
  }) async {
    return _resolve(
      isMovie: true,
      kurdFilmId: kurdFilmId,
      tmdbId: tmdbId,
    );
  }

  Future<KurdFilmPlaybackResult> resolveEpisode({
    String? kurdFilmId,
    int? tmdbId,
    required int season,
    required int episode,
  }) async {
    return _resolve(
      isMovie: false,
      kurdFilmId: kurdFilmId,
      tmdbId: tmdbId,
      season: season,
      episode: episode,
    );
  }

  /// Re-resolve when a previous result has expired.
  Future<KurdFilmPlaybackResult> resolveFresh(KurdFilmPlaybackResult previous, {
    String? kurdFilmId,
    int? tmdbId,
    bool isMovie = true,
    int? season,
    int? episode,
  }) {
    if (isMovie) {
      return resolveMovie(kurdFilmId: kurdFilmId, tmdbId: tmdbId);
    }
    return resolveEpisode(
      kurdFilmId: kurdFilmId,
      tmdbId: tmdbId,
      season: season ?? 1,
      episode: episode ?? 1,
    );
  }

  Future<KurdFilmPlaybackResult> _resolve({
    required bool isMovie,
    String? kurdFilmId,
    int? tmdbId,
    int? season,
    int? episode,
  }) async {
    String? vtt;
    String? vttLabel;
    String? sourceHint;
    String embedHost = defaultEmbedHost;
    int? resolvedTmdb = tmdbId;

    if (kurdFilmId != null && kurdFilmId.isNotEmpty) {
      final detail = await _fetchDetail(
        isMovie: isMovie,
        kurdFilmId: kurdFilmId,
      );
      resolvedTmdb ??= _readTmdbId(detail);
      final embed = _extractEmbed(detail, season: season, episode: episode);
      if (embed != null) {
        embedHost = embed.host;
        vtt = embed.vtt;
        vttLabel = embed.vttLabel;
        sourceHint = embed.source;
      }
    }

    if (resolvedTmdb == null || resolvedTmdb <= 0) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.notFound,
        'Missing TMDB id for KurdFilm playback.',
      );
    }

    // Prefer proxied third-party HLS. `source=self` yields self-encrypt URLs
    // that require a browser link handshake (403 X-Why: nolink).
    final playerJson = await _fetchPlayerSources(
      embedHost: embedHost,
      isMovie: isMovie,
      tmdbId: resolvedTmdb,
      season: season,
      episode: episode,
      vtt: vtt,
      vttLabel: vttLabel,
      // Only pass source when it is not "self".
      source: (sourceHint != null && sourceHint != 'self') ? sourceHint : null,
    );

    return _pickPlayable(playerJson, embedHost: embedHost);
  }

  Future<Map<String, dynamic>> _fetchDetail({
    required bool isMovie,
    required String kurdFilmId,
  }) async {
    final path = isMovie ? 'movies' : 'tvshows';
    final uri = Uri.parse('$apiBaseUrl/$path/$kurdFilmId');
    final response = await _get(uri, headers: apiHeaders);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.authRequired,
        'KurdFilm detail requires authentication.',
      );
    }
    if (response.statusCode == 404) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.notFound,
        'KurdFilm title not found.',
      );
    }
    if (response.statusCode == 502 ||
        response.statusCode == 503 ||
        response.statusCode == 504) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.serverUnavailable,
        'KurdFilm API unavailable.',
      );
    }
    if (response.statusCode != 200) {
      throw KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.network,
        'KurdFilm detail failed (${response.statusCode}).',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.unknown,
        'Invalid KurdFilm detail response.',
      );
    }
    final data = decoded['data'];
    if (data is Map<String, dynamic>) return data;
    return decoded;
  }

  Future<Map<String, dynamic>> _fetchPlayerSources({
    required String embedHost,
    required bool isMovie,
    required int tmdbId,
    int? season,
    int? episode,
    String? vtt,
    String? vttLabel,
    String? source,
  }) async {
    final path = isMovie
        ? '/player/movie/$tmdbId'
        : '/player/tv/$tmdbId/${season ?? 1}/${episode ?? 1}';
    final params = <String, String>{};
    if (vtt != null && vtt.isNotEmpty) params['vtt'] = vtt;
    if (vttLabel != null && vttLabel.isNotEmpty) params['vttlabel'] = vttLabel;
    if (source != null && source.isNotEmpty) params['source'] = source;

    final uri = Uri.parse('$embedHost$path').replace(queryParameters: params.isEmpty ? null : params);
    final headers = {
      'Accept': 'application/json',
      'User-Agent': KurdFilmProvider.userAgent,
      'Referer': '$embedHost/',
      'Origin': embedHost,
    };

    final response = await _get(uri, headers: headers);
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.authRequired,
        'Embed player requires authentication.',
      );
    }
    if (response.statusCode == 404) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.noStream,
        'Player sources not found.',
      );
    }
    if (response.statusCode != 200) {
      throw KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.network,
        'Player sources failed (${response.statusCode}).',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.unknown,
        'Invalid player response.',
      );
    }
    return decoded;
  }

  Future<KurdFilmPlaybackResult> _pickPlayable(
    Map<String, dynamic> playerJson, {
    required String embedHost,
  }) async {
    final expiresAt = _parseExpires(playerJson['expiresAt']);
    if (expiresAt != null && DateTime.now().toUtc().isAfter(expiresAt.toUtc())) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.expired,
        'Stream URL already expired.',
      );
    }

    final sources = playerJson['sources'];
    if (sources is! List || sources.isEmpty) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.noStream,
        'No sources in player response.',
      );
    }

    final candidates = <Map<String, dynamic>>[];
    for (final raw in sources) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final url = (map['url'] ?? '').toString();
      if (url.isEmpty) continue;
      candidates.add(map);
    }
    if (candidates.isEmpty) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.noStream,
        'Sources missing URLs.',
      );
    }

    // Prefer proxied / non-self-encrypt HLS that ExoPlayer can fetch directly.
    Map<String, dynamic>? chosen;
    for (final c in candidates) {
      final url = c['url'].toString();
      final type = (c['type'] ?? '').toString().toLowerCase();
      if (_isSelfEncrypt(url)) continue;
      if (type == 'hls' || url.contains('.m3u8') || url.contains('/v1/proxy')) {
        chosen = c;
        break;
      }
    }
    chosen ??= candidates.cast<Map<String, dynamic>?>().firstWhere(
          (c) => !_isSelfEncrypt(c!['url'].toString()),
          orElse: () => null,
        );
    if (chosen == null) {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.unsupported,
        'Only browser-linked self streams are available.',
      );
    }

    final streamUrl = chosen['url'].toString();
    final type = (chosen['type'] ?? 'hls').toString().toLowerCase();
    if (type != 'hls' &&
        !streamUrl.contains('.m3u8') &&
        !streamUrl.contains('/v1/proxy') &&
        !streamUrl.contains('.mp4')) {
      throw KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.unsupported,
        'Unsupported stream type: $type',
      );
    }

    final subtitles = await _collectSubtitles(
      playerJson['subtitles'],
      embedHost: embedHost,
    );
    final preferred = subtitles.cast<PlaybackSubtitle?>().firstWhere(
          (t) => t!.isKurdish,
          orElse: () => subtitles.isEmpty ? null : subtitles.first,
        );
    final subtitleUrl = preferred?.url;

    final provider = chosen['provider'];
    String? providerId;
    if (provider is Map) {
      providerId = (provider['id'] ?? provider['name'])?.toString();
    }

    return KurdFilmPlaybackResult(
      streamUrl: streamUrl,
      headers: playbackHeadersFor(streamUrl),
      subtitleUrl: subtitleUrl,
      subtitles: subtitles,
      expiresAt: expiresAt,
      providerId: providerId,
      streamType: type.isEmpty ? 'hls' : type,
    );
  }

  int? _readTmdbId(Map<String, dynamic> detail) {
    final raw = detail['tmdb_id'] ?? detail['tmdbId'];
    if (raw is int) return raw;
    if (raw != null) return int.tryParse(raw.toString());
    return null;
  }

  _EmbedInfo? _extractEmbed(
    Map<String, dynamic> detail, {
    int? season,
    int? episode,
  }) {
    String? embedUrl = detail['embed_url']?.toString();

    if (season != null && episode != null) {
      final seasons = detail['seasons'];
      if (seasons is List) {
        for (final s in seasons) {
          if (s is! Map) continue;
          if ((s['number'] as num?)?.toInt() != season) continue;
          final episodes = s['episodes'];
          if (episodes is! List) continue;
          for (final e in episodes) {
            if (e is! Map) continue;
            if ((e['number'] as num?)?.toInt() != episode) continue;
            embedUrl = (e['embed_url'] ?? embedUrl)?.toString();
            final servers = e['servers'];
            if ((embedUrl == null || embedUrl.isEmpty) && servers is List && servers.isNotEmpty) {
              final first = servers.first;
              if (first is Map) embedUrl = first['url']?.toString();
            }
            break;
          }
        }
      }
    } else {
      final servers = detail['servers'];
      if ((embedUrl == null || embedUrl.isEmpty) &&
          servers is List &&
          servers.isNotEmpty) {
        final first = servers.first;
        if (first is Map) embedUrl = first['url']?.toString();
      }
    }

    if (embedUrl == null || embedUrl.isEmpty) return null;
    return _EmbedInfo.parse(embedUrl);
  }

  /// Kurdish tracks are served from self-encrypt and 403 until the embed
  /// player's `/_open` handshake returns a short-lived token.
  Future<List<PlaybackSubtitle>> _collectSubtitles(
    dynamic rawSubs, {
    required String embedHost,
  }) async {
    if (rawSubs is! List) return const [];
    final tracks = <PlaybackSubtitle>[];
    final headers = <String, String>{
      'User-Agent': KurdFilmProvider.userAgent,
      'Referer': '$embedHost/',
      'Origin': embedHost,
      'Accept': '*/*',
    };
    for (final raw in rawSubs) {
      if (raw is! Map) continue;
      var url = (raw['url'] ?? '').toString();
      if (url.isEmpty) continue;
      final label = (raw['label'] ?? 'Subtitle').toString();
      final self = raw['self'] == true || _isSelfEncrypt(url);
      if (self) {
        final linked = await _linkSelfSubtitle(url, embedHost);
        if (linked == null) continue;
        url = linked;
      }
      tracks.add(PlaybackSubtitle(
        label: label,
        url: url,
        format: url.toLowerCase().contains('.srt') ? 'srt' : 'vtt',
        headers: headers,
      ));
    }
    return tracks;
  }

  Future<String?> _linkSelfSubtitle(String url, String embedHost) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty || uri.path.isEmpty) return null;
    final openUri = Uri.parse('${uri.scheme}://${uri.host}/_open');
    http.Response response;
    try {
      response = await _client
          .post(
            openUri,
            headers: {
              'User-Agent': KurdFilmProvider.userAgent,
              'Referer': '$embedHost/',
              'Origin': embedHost,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'s': uri.path, 'sk': '', 't': ''}),
          )
          .timeout(requestTimeout);
    } catch (_) {
      return null;
    }
    if (response.statusCode != 200) return null;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      final token = decoded['s']?.toString() ?? '';
      if (token.isEmpty) return null;
      final query = uri.hasQuery ? '?${uri.query}' : '';
      return '${uri.scheme}://${uri.host}/_k/$token${uri.path}$query';
    } catch (_) {
      return null;
    }
  }

  Future<http.Response> _get(Uri uri, {required Map<String, String> headers}) async {
    try {
      return await _client
          .get(uri, headers: headers)
          .timeout(requestTimeout);
    } on TimeoutException {
      throw const KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.timeout,
        'KurdFilm request timed out.',
      );
    } on http.ClientException catch (e) {
      throw KurdFilmPlaybackException(
        KurdFilmPlaybackErrorCode.network,
        'Network error: ${e.message}',
      );
    }
  }

  static bool _isSelfEncrypt(String url) =>
      url.contains('self-encrypt.') || url.contains('self_encrypt');

  static DateTime? _parseExpires(dynamic raw) {
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }
}

class _EmbedInfo {
  final String host;
  final String? vtt;
  final String? vttLabel;
  final String? source;

  const _EmbedInfo({
    required this.host,
    this.vtt,
    this.vttLabel,
    this.source,
  });

  /// KurdFilm wraps the real embed as:
  /// `https://kurdfilm.krd/play-kf-proxy?url=<encoded embed>`
  factory _EmbedInfo.parse(String embedOrProxyUrl) {
    final outer = Uri.parse(embedOrProxyUrl);
    var target = outer;
    final proxied = outer.queryParameters['url'];
    if (proxied != null && proxied.isNotEmpty) {
      target = Uri.parse(proxied);
    }
    final host = '${target.scheme}://${target.host}';
    return _EmbedInfo(
      host: host.isNotEmpty ? host : KurdFilmPlaybackResolver.defaultEmbedHost,
      vtt: target.queryParameters['vtt'],
      vttLabel: target.queryParameters['vttlabel'],
      source: target.queryParameters['source'],
    );
  }
}
