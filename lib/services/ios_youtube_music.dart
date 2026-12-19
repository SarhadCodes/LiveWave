import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../models/wave_music_track.dart';

/// iOS catalog and audio-only stream lookup.
/// Android keeps NewPipe. This file is not used on Android.
class IosYoutubeMusic {
  IosYoutubeMusic._();

  static final YoutubeExplode _yt = YoutubeExplode(_MusicYoutubeHttpClient());

  static Future<Map<String, dynamic>> invoke(String method, Map<String, dynamic> args) async {
    switch (method) {
      case 'musicSongs':
        final items = await _songs(
          args['query']?.toString() ?? '',
          (args['limit'] as num?)?.toInt() ?? 20,
        );
        return {'items': items, 'data': items};
      case 'searchMusic':
        return _search(
          args['query']?.toString() ?? '',
          (args['limit'] as num?)?.toInt() ?? 20,
        );
      case 'loadCollection':
        return _collection(
          url: args['url']?.toString() ?? '',
          kind: args['kind']?.toString() ?? 'playlist',
          name: args['name']?.toString() ?? '',
        );
      default:
        return const {};
    }
  }

  static const Map<String, String> _playbackHeaders = {
    // Match the Android music engine: googlevideo rejects bare GETs and weak UAs.
    'User-Agent':
        'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 '
        '(KHTML, like Gecko) Version/17.4 Mobile/15E148 Safari/604.1',
    'Referer': 'https://music.youtube.com/',
    'Origin': 'https://music.youtube.com',
    'Accept': '*/*',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  static Future<WaveMusicTrack> resolveTrack(
    WaveMusicTrack track, {
    Set<String> excludeKeys = const {},
  }) async {
    final source = track.permalinkUrl.trim().isNotEmpty ? track.permalinkUrl : track.providerId;
    final id = _videoId(source);
    debugPrint('[WAVE_IOS_MUSIC] resolve started title=${track.title} id=$id exclude=${excludeKeys.length}');
    if (id.isEmpty) {
      debugPrint('[WAVE_IOS_MUSIC] resolve empty id title=${track.title}');
      return track.copyWith(audioUrl: '');
    }
    // Default lookup tries the Android client first and often burns the
    // whole timeout on a 403. Music clients that skip deciphering go first.
    Object? lastError;
    for (final client in _streamClients) {
      final name = _clientName(client);
      try {
        final manifest = await _yt.videos.streamsClient
            .getManifest(
              id,
              ytClients: [client],
              requireWatchPage: false,
            )
            .timeout(const Duration(seconds: 8));
        final candidates = _audioCandidates(manifest.audioOnly, excludeKeys: excludeKeys);
        if (candidates.isEmpty) {
          debugPrint(
            '[WAVE_IOS_MUSIC] resolve no candidate title=${track.title} id=$id '
            'client=$name audioOnly=${manifest.audioOnly.length}',
          );
          continue;
        }
        for (final chosen in candidates) {
          final url = chosen.url.toString();
          if (!url.startsWith('http')) continue;
          final headers = await _headersThatOpen(chosen.url, client);
          if (headers == null) continue;
          final uri = Uri.parse(url);
          final mime = chosen.container == StreamContainer.m3u8 ? 'audio/mpegurl' : 'audio/mp4';
          debugPrint(
            '[WAVE_IOS_MUSIC] resolve ok title=${track.title} id=$id client=$name '
            'host=${uri.host} path=${uri.path} mime=$mime '
            'container=${chosen.container.name} codec=${chosen.audioCodec} urlExists=true',
          );
          return track.copyWith(
            audioUrl: url,
            mimeType: mime,
            streamHeaders: headers,
          );
        }
      } on TimeoutException {
        lastError = 'timeout';
        debugPrint('[WAVE_IOS_MUSIC] resolve timeout title=${track.title} id=$id client=$name');
      } catch (e) {
        lastError = e;
        debugPrint(
          '[WAVE_IOS_MUSIC] resolve client failed title=${track.title} id=$id '
          'client=$name type=${e.runtimeType}',
        );
      }
    }
    debugPrint(
      '[WAVE_IOS_MUSIC] resolve failed id=$id title=${track.title} '
      'type=${lastError.runtimeType}',
    );
    return track.copyWith(audioUrl: '');
  }

  static String _clientName(YoutubeApiClient client) {
    final context = client.payload['context'];
    if (context is! Map) return 'client';
    final inner = context['client'];
    if (inner is! Map) return 'client';
    return inner['clientName']?.toString() ?? 'client';
  }

  /// Order matters: these return AAC or HLS without the Android cipher path.
  static final List<YoutubeApiClient> _streamClients = [
    YoutubeApiClient.ios,
    YoutubeApiClient.androidMusic,
    YoutubeApiClient.mediaConnect,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.tv,
  ];

  /// Host+path only — never include signed query params.
  static String streamKey(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    return '${uri.host}${uri.path}';
  }

  /// googlevideo answers HEAD with 403 even when a Range GET can play.
  /// The library treats that HEAD as fatal and drops every stream.
  static Future<Map<String, String>?> _headersThatOpen(
    Uri url,
    YoutubeApiClient client,
  ) async {
    final attempts = <Map<String, String>>[_playbackHeaders];
    final clientUa = _clientUserAgent(client);
    if (clientUa != null && clientUa != _playbackHeaders['User-Agent']) {
      attempts.add({..._playbackHeaders, 'User-Agent': clientUa});
    }
    for (final headers in attempts) {
      final status = await _rangeStatus(url, headers);
      if (status == 200 || status == 206) return headers;
    }
    debugPrint('[WAVE_IOS_MUSIC] stream rejected host=${url.host}');
    return null;
  }

  static String? _clientUserAgent(YoutubeApiClient client) {
    final context = client.payload['context'];
    if (context is! Map) return null;
    final inner = context['client'];
    if (inner is! Map) return null;
    final ua = inner['userAgent']?.toString().trim() ?? '';
    return ua.isEmpty ? null : ua;
  }

  static Future<int> _rangeStatus(Uri url, Map<String, String> headers) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(url).timeout(const Duration(seconds: 8));
      headers.forEach(request.headers.set);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1');
      final response = await request.close().timeout(const Duration(seconds: 8));
      await response.drain<void>();
      return response.statusCode;
    } catch (_) {
      return -1;
    } finally {
      client.close(force: true);
    }
  }

  static List<AudioOnlyStreamInfo> _audioCandidates(
    List<AudioOnlyStreamInfo> streams, {
    Set<String> excludeKeys = const {},
  }) {
    final chosen = _chooseAudio(streams, excludeKeys: excludeKeys);
    if (chosen == null) return const [];
    final rest = streams.where((stream) {
      if (identical(stream, chosen)) return false;
      if (excludeKeys.contains(streamKey(stream.url.toString()))) return false;
      return stream.container == StreamContainer.mp4 || stream.container == StreamContainer.m3u8;
    });
    return [chosen, ...rest];
  }

  static AudioOnlyStreamInfo? _chooseAudio(
    List<AudioOnlyStreamInfo> streams, {
    Set<String> excludeKeys = const {},
  }) {
    // AVPlayer plays AAC in MP4. Prefer itag-style mp4a.40.2 near 128 kbps.
    final aac = streams
        .where(
          (stream) =>
              stream.container == StreamContainer.mp4 &&
              stream.audioCodec.toLowerCase().contains('mp4a'),
        )
        .toList();
    final mp4 = streams.where((stream) => stream.container == StreamContainer.mp4).toList();
    final hls = streams.where((stream) => stream.container == StreamContainer.m3u8).toList();
    final pool = aac.isNotEmpty ? aac : (mp4.isNotEmpty ? mp4 : hls);
    final usable = pool.where((stream) => !excludeKeys.contains(streamKey(stream.url.toString()))).toList();
    // If the preferred pool was fully excluded, fall back to any remaining audio-only.
    final candidates = usable.isNotEmpty
        ? usable
        : streams.where((stream) => !excludeKeys.contains(streamKey(stream.url.toString()))).where((stream) {
            return stream.container == StreamContainer.mp4 || stream.container == StreamContainer.m3u8;
          }).toList();
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final da = (a.bitrate.bitsPerSecond - 128000).abs();
      final db = (b.bitrate.bitsPerSecond - 128000).abs();
      return da.compareTo(db);
    });
    return candidates.first;
  }

  static Future<List<Map<String, dynamic>>> _songs(String query, int limit) async {
    final q = query.trim().isEmpty ? 'music' : query.trim();
    // search() maps every row through upload-date parsing and aborts the whole
    // page when YouTube sends a compact value such as "Streamed 7h ago".
    // searchContent returns the raw rows, so one odd date cannot drop the page.
    final results = await _yt.search.searchContent(q, filter: TypeFilters.video);
    final tracks = <Map<String, dynamic>>[];
    for (final item in results) {
      try {
        if (item is! SearchVideo || item.isLive) continue;
        final duration = _clockDuration(item.duration);
        if (!_keep(item.title, duration)) continue;
        tracks.add(_trackMap(item, duration));
        if (tracks.length >= limit) break;
      } catch (e) {
        debugPrint('[WAVE_IOS] skip catalog row: ${e.runtimeType}');
      }
    }
    debugPrint('[WAVE_IOS] catalog query=$q tracks=${tracks.length}');
    return tracks;
  }

  static Future<Map<String, dynamic>> _search(String query, int limit) async {
    final tracks = await _songs(query, limit.clamp(1, 25));
    return {
      'tracks': tracks,
      'artists': const <Map<String, dynamic>>[],
      'albums': const <Map<String, dynamic>>[],
      'playlists': const <Map<String, dynamic>>[],
    };
  }

  static Future<Map<String, dynamic>> _collection({
    required String url,
    required String kind,
    required String name,
  }) async {
    final query = name.trim().isNotEmpty ? name.trim() : url;
    final tracks = await _songs(query, 20);
    return {
      'kind': kind,
      'title': name,
      'url': url,
      'artworkUrl': tracks.isEmpty ? '' : tracks.first['artworkUrl'],
      'trackCount': tracks.length,
      'tracks': tracks,
    };
  }

  static Map<String, dynamic> _trackMap(SearchVideo video, Duration? duration) {
    final seconds = duration?.inSeconds ?? 0;
    final id = video.id.value;
    return {
      'type': 'track',
      'id': id,
      'title': video.title,
      'artist': video.author,
      'artistUrl': video.channelId,
      'album': '',
      'durationMs': seconds > 0 ? seconds * 1000 : 0,
      'artworkUrl': ThumbnailSet(id).mediumResUrl,
      'url': 'https://www.youtube.com/watch?v=$id',
    };
  }

  static Duration? _clockDuration(String raw) {
    final parts = raw.trim().split(':');
    if (raw.trim().isEmpty || parts.isEmpty) return null;
    final numbers = <int>[];
    for (final part in parts) {
      final value = int.tryParse(part.trim());
      if (value == null) return null;
      numbers.add(value);
    }
    if (numbers.length == 3) {
      return Duration(hours: numbers[0], minutes: numbers[1], seconds: numbers[2]);
    }
    if (numbers.length == 2) {
      return Duration(minutes: numbers[0], seconds: numbers[1]);
    }
    if (numbers.length == 1) return Duration(seconds: numbers[0]);
    return null;
  }

  static bool _keep(String title, Duration? duration) {
    final text = title.toLowerCase();
    if (text.contains('full album') || text.contains('podcast') || text.contains('live stream')) {
      return false;
    }
    final seconds = duration?.inSeconds ?? 0;
    if (seconds > 0 && (seconds < 45 || seconds > 600)) return false;
    return true;
  }

  static String _videoId(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    try {
      return VideoId(trimmed).value;
    } catch (_) {
      final match = RegExp(r'[\w-]{11}').firstMatch(trimmed);
      return match?.group(0) ?? '';
    }
  }
}

/// Lets manifest lookup keep streams when googlevideo rejects the library HEAD.
class _MusicYoutubeHttpClient extends YoutubeHttpClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await super.send(request);
    final host = request.url.host;
    if (request.method == 'HEAD' &&
        response.statusCode == 403 &&
        host.contains('googlevideo.com')) {
      await response.stream.drain<void>();
      return http.StreamedResponse(
        const Stream<List<int>>.empty(),
        200,
        request: request,
      );
    }
    return response;
  }
}
