import 'dart:convert';

import 'package:http/http.dart' as http;

import 'beenar_provider.dart';

class BeenarVideo {
  final String id;
  final String category;
  final String url;
  final String quality;
  final String serverId;
  final String serverName;

  const BeenarVideo({
    required this.id,
    required this.category,
    required this.url,
    required this.quality,
    required this.serverId,
    required this.serverName,
  });
}

class BeenarPlaybackSource {
  final String serverId;
  final String label;
  final String quality;
  final String streamUrl;
  final Map<String, String> headers;

  const BeenarPlaybackSource({
    required this.serverId,
    required this.label,
    required this.quality,
    required this.streamUrl,
    required this.headers,
  });
}

class BeenarPlaybackOptions {
  final List<BeenarPlaybackSource> playable;
  final List<String> externalPages;

  const BeenarPlaybackOptions({
    required this.playable,
    required this.externalPages,
  });
}

int beenarHistoryId(String beenarId) {
  final parsed = int.tryParse(beenarId)?.abs() ?? beenarId.hashCode.abs();
  return parsed == 0 ? -1 : -parsed;
}

/// Resolves Beenar embed pages that publish a direct HLS playlist or MP4 file.
/// Iframe-only hosts are returned as external pages and are not given to ExoPlayer.
class BeenarPlaybackResolver {
  BeenarPlaybackResolver({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  static final RegExp _mediaUrl = RegExp(
    r'''https?:[^'"\s>]+\.(?:m3u8|mp4)(?:\?[^'"\s>]*)?''',
    caseSensitive: false,
  );

  Future<BeenarPlaybackOptions> resolveMovie(String beenarId) async {
    final data = await _document('${BeenarProvider.apiRoot}/client/title-show/$beenarId');
    return _resolveVideos(_videosIn(data));
  }

  Future<BeenarPlaybackOptions> resolveEpisode(
    String beenarId, {
    required int season,
    required int episode,
  }) async {
    final data = await _document('${BeenarProvider.apiRoot}/client/series-show/$beenarId?part=2');
    var videos = _episodeVideos(data, season, episode);
    if (videos.isEmpty) {
      final seasonId = _seasonId(data, season);
      if (seasonId != null) {
        final seasonDoc = await _jsonMap('${BeenarProvider.apiRoot}/client/series-season/$seasonId');
        videos = _videosOnEpisodeList(seasonDoc['episodes'], episode);
      }
    }
    return _resolveVideos(videos);
  }

  Future<BeenarPlaybackSource?> sourceById(List<BeenarPlaybackSource> sources, String? serverId) async {
    if (sources.isEmpty) return null;
    for (final source in sources) {
      if (serverId != null && serverId.isNotEmpty && source.serverId == serverId) return source;
    }
    return sources.first;
  }

  Future<Map<String, dynamic>> _document(String url) async {
    final json = await _jsonMap(url);
    final data = json['data'];
    if (data is! Map) return const {};
    return Map<String, dynamic>.from(data);
  }

  Future<Map<String, dynamic>> _jsonMap(String url) async {
    final response = await _client.get(Uri.parse(url), headers: BeenarProvider.defaultHeaders);
    if (response.statusCode != 200) return const {};
    final json = jsonDecode(response.body);
    if (json is! Map) return const {};
    return Map<String, dynamic>.from(json);
  }

  String? _seasonId(Map<String, dynamic> data, int season) {
    final seasons = data['seasons'];
    if (seasons is! List) return null;
    for (final rawSeason in seasons) {
      if (rawSeason is! Map) continue;
      final number = int.tryParse('${rawSeason['number'] ?? rawSeason['season_number'] ?? ''}');
      if (number != season) continue;
      final id = rawSeason['id']?.toString().trim() ?? '';
      if (id.isEmpty || id == 'null') return null;
      return id;
    }
    return null;
  }

  List<BeenarVideo> _videosOnEpisodeList(dynamic episodes, int episode) {
    if (episodes is! List) return const [];
    for (final rawEpisode in episodes) {
      if (rawEpisode is! Map) continue;
      final episodeNumber = int.tryParse('${rawEpisode['episode_number'] ?? rawEpisode['number'] ?? ''}');
      if (episodeNumber != episode) continue;
      return _videosIn(Map<String, dynamic>.from(rawEpisode));
    }
    return const [];
  }

  List<BeenarVideo> _episodeVideos(Map<String, dynamic> data, int season, int episode) {
    final seasons = data['seasons'];
    if (seasons is! List) return const [];
    for (final rawSeason in seasons) {
      if (rawSeason is! Map) continue;
      final number = int.tryParse('${rawSeason['number'] ?? rawSeason['season_number'] ?? ''}');
      if (number != season) continue;
      final videos = _videosOnEpisodeList(rawSeason['episodes'], episode);
      if (videos.isNotEmpty) return videos;
    }
    return const [];
  }

  List<BeenarVideo> _videosIn(Map<String, dynamic> json) {
    final videos = <BeenarVideo>[];
    void walk(dynamic node) {
      if (node is Map) {
        if (node['url'] != null && node['category'] != null) {
          final url = node['url'].toString().trim();
          if (url.startsWith('//')) {
            videos.add(_video(node, 'https:$url'));
          } else if (url.startsWith('http://') || url.startsWith('https://')) {
            videos.add(_video(node, url));
          }
        }
        for (final value in node.values) {
          walk(value);
        }
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    walk(json);
    return videos;
  }

  BeenarVideo _video(Map node, String url) {
    final server = node['server'];
    final name = server is Map ? (server['name'] ?? server['title'] ?? '').toString() : server?.toString() ?? '';
    return BeenarVideo(
      id: (node['id'] ?? '').toString(),
      category: (node['category'] ?? '').toString().toLowerCase(),
      url: url,
      quality: (node['quality'] ?? '').toString(),
      serverId: (node['server_id'] ?? '').toString(),
      serverName: name.trim().isEmpty ? 'Source' : name.trim(),
    );
  }

  Future<BeenarPlaybackOptions> _resolveVideos(List<BeenarVideo> videos) async {
    final playable = <BeenarPlaybackSource>[];
    final external = <String>[];
    final seen = <String>{};
    for (final video in videos) {
      if (video.category != 'full') continue;
      if (!seen.add(video.url)) continue;
      final source = await _resolvePage(video);
      if (source != null) {
        playable.add(source);
      } else {
        external.add(video.url);
      }
    }
    return BeenarPlaybackOptions(playable: playable, externalPages: external);
  }

  Future<BeenarPlaybackSource?> _resolvePage(BeenarVideo video) async {
    final host = Uri.tryParse(video.url)?.host.toLowerCase() ?? '';
    final supported = host.contains('vidmoly') || host == 'sendvid.com' || host.endsWith('.sendvid.com');
    if (!supported) return null;
    try {
      final page = await _client.get(Uri.parse(video.url), headers: {
        ...BeenarProvider.defaultHeaders,
        'Accept': 'text/html,application/xhtml+xml',
        'Referer': '${BeenarProvider.siteOrigin}/',
      });
      if (page.statusCode != 200) return null;
      final text = page.body.replaceAll(r'\/', '/');
      final streams = _mediaUrl.allMatches(text).map((match) => match.group(0)!).toSet();
      if (streams.isEmpty) return null;
      final headers = {
        'User-Agent': BeenarProvider.userAgent,
        'Referer': video.url,
      };
      for (final stream in streams) {
        final sample = await _sample(stream, headers);
        if (sample == null) continue;
        final type = sample.type;
        final isPlaylist = stream.toLowerCase().contains('.m3u8');
        final playlistOk = isPlaylist && (sample.text.startsWith('#EXTM3U') || type.contains('mpegurl'));
        final fileOk = !isPlaylist && (type.contains('video') || type.contains('mp4') || sample.text.contains('ftyp'));
        if (!playlistOk && !fileOk) continue;
        return BeenarPlaybackSource(
          serverId: video.serverId,
          label: video.serverName,
          quality: video.quality,
          streamUrl: stream,
          headers: headers,
        );
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Reads only the start of a media response so an MP4 is not downloaded in full.
  Future<({String type, String text})?> _sample(String url, Map<String, String> headers) async {
    final ranged = await _prefix(url, headers, ranged: true);
    if (ranged != null) return ranged;
    return _prefix(url, headers, ranged: false);
  }

  Future<({String type, String text})?> _prefix(
    String url,
    Map<String, String> headers, {
    required bool ranged,
  }) async {
    final request = http.Request('GET', Uri.parse(url));
    request.headers.addAll({...headers, 'Accept': '*/*'});
    if (ranged) request.headers['Range'] = 'bytes=0-4095';
    final streamed = await _client.send(request);
    if (streamed.statusCode != 200 && streamed.statusCode != 206) {
      await streamed.stream.drain<void>();
      return null;
    }
    final type = (streamed.headers['content-type'] ?? '').toLowerCase();
    final bytes = <int>[];
    await for (final chunk in streamed.stream) {
      bytes.addAll(chunk);
      if (bytes.length >= 512) break;
    }
    if (bytes.isEmpty) return null;
    return (type: type, text: String.fromCharCodes(bytes));
  }
}
