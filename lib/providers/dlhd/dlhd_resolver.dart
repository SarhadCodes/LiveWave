import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'dlhd_channel.dart';
import 'dlhd_config.dart';

/// Resolves a DLHD channel/player page into a fresh playable HLS URL.
/// UI/player must not know how this works — only consume [DlhdResolvedStream].
class DlhdResolver {
  DlhdResolver({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, String> _cookies = {};

  static const _ua =
      'Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  Future<DlhdResolvedStream> resolve(DlhdChannel channel) async {
    debugPrint('[DLHD] Resolving channel: ${channel.id}');
    debugPrint('[DLHD] Player URL: ${channel.playerUrl}');
    _cookies.clear();

    final errors = <String>[];

    // Fast path first: dembed unwrap (works when bluetier CDN is refused).
    if (!kDlhdPreferPlayerEndpoint) {
      try {
        final resolved = await _resolveViaStreamEmbed(channel);
        _logResolved(resolved);
        return resolved;
      } catch (e) {
        errors.add('stream-embed: $e');
        debugPrint('[DLHD] Resolver error: stream-embed failed: $e');
      }
      try {
        final resolved = await _resolveViaPlayerEndpoint(channel);
        _logResolved(resolved);
        return resolved;
      } catch (e) {
        errors.add('player-endpoint: $e');
        debugPrint('[DLHD] Resolver error: player-endpoint failed: $e');
      }
    } else {
      try {
        final resolved = await _resolveViaPlayerEndpoint(channel);
        _logResolved(resolved);
        return resolved;
      } catch (e) {
        errors.add('player-endpoint: $e');
        debugPrint('[DLHD] Resolver error: player-endpoint failed: $e');
      }
      try {
        final resolved = await _resolveViaStreamEmbed(channel);
        _logResolved(resolved);
        return resolved;
      } catch (e) {
        errors.add('stream-embed: $e');
        debugPrint('[DLHD] Resolver error: stream-embed failed: $e');
      }
    }

    throw StateError(
      'DLHD resolve failed for ${channel.id}: ${errors.join(' | ')}',
    );
  }

  void _logResolved(DlhdResolvedStream resolved) {
    debugPrint('[DLHD] Resolved stream: ${_short(resolved.url)}');
    debugPrint('[DLHD] Stream type: ${resolved.streamType}');
    if (resolved.needsSegmentUnwrap) {
      debugPrint('[DLHD] Segment unwrap required');
    }
    if (resolved.expiresAt != null) {
      debugPrint(
        '[DLHD] Stream expires: ${resolved.expiresAt!.toIso8601String()}',
      );
    }
  }

  /// wideiptv path — often blocked (connection refused). Short timeouts.
  Future<DlhdResolvedStream> _resolveViaPlayerEndpoint(
    DlhdChannel channel,
  ) async {
    final watchUrl = channel.playerUrl.trim().isNotEmpty
        ? channel.playerUrl.trim()
        : '$kDlhdBaseHost/watch.php?id=${channel.id}';
    final playerPage = '$kDlhdBaseHost/player/stream-${channel.id}.php';

    final pageHtml =
        await _getHtml(playerPage, referer: watchUrl, timeout: _fastTimeout);
    final outerIframe = _firstIframeSrc(pageHtml);
    if (outerIframe == null) {
      throw StateError('No iframe on player page');
    }

    final outerAbs = _absolutize(outerIframe, playerPage);
    final outerHtml =
        await _getHtml(outerAbs, referer: playerPage, timeout: _fastTimeout);
    final innerIframe = _firstIframeSrc(outerHtml) ?? outerAbs;
    final innerAbs = _absolutize(innerIframe, outerAbs);

    final playerHtml = innerAbs == outerAbs
        ? outerHtml
        : await _getHtml(innerAbs, referer: outerAbs, timeout: _fastTimeout);

    final streamUrl = _extractJsStreamUrl(playerHtml);
    if (streamUrl == null || streamUrl.isEmpty) {
      throw StateError('No streamUrl in wideiptv player HTML');
    }
    if (!_looksLikeHls(streamUrl)) {
      throw StateError('Resolved URL is not HLS: ${_short(streamUrl)}');
    }

    final expiresSec = _extractTokenExpiresIn(playerHtml) ?? 300;
    final expiresAt = DateTime.now().add(Duration(seconds: expiresSec));
    final origin = _originOf(innerAbs) ?? 'https://wideiptv.top';
    final headers = _playbackHeaders(
      referer: '$origin/',
      origin: origin,
    );

    await _preflightPlaylist(streamUrl, headers, timeout: _fastTimeout);

    return DlhdResolvedStream(
      url: streamUrl,
      headers: headers,
      streamType: 'HLS',
      expiresAt: expiresAt,
      refererPage: innerAbs,
      needsSegmentUnwrap: false,
    );
  }

  /// Fast dembed path: hit daddy.php directly (skip intermediate stream.php hop).
  Future<DlhdResolvedStream> _resolveViaStreamEmbed(DlhdChannel channel) async {
    final streamPage = '$kDlhdBaseHost/stream/stream-${channel.id}.php';
    final embedAbs =
        '$kDlhdDembedHost/premiumtv/daddy.php?id=${channel.id}';

    final embedHtml = await _getHtml(
      embedAbs,
      referer: streamPage,
      timeout: _normalTimeout,
    );

    final m3u8 = _extractM3u8(embedHtml);
    if (m3u8 == null) {
      throw StateError('No .m3u8 found in embed HTML');
    }

    final origin = _originOf(embedAbs) ?? kDlhdDembedHost;
    final headers = _playbackHeaders(referer: '$origin/', origin: origin);
    headers[DlhdResolvedStream.unwrapHeader] = '1';

    if (!kDlhdSkipDembedPreflight) {
      await _preflightPlaylist(m3u8, headers, timeout: _fastTimeout);
    } else {
      debugPrint('[DLHD] Skipping dembed playlist preflight');
    }

    return DlhdResolvedStream(
      url: m3u8,
      headers: headers,
      streamType: 'HLS',
      expiresAt: DateTime.now().add(kDlhdResolveCacheTtl),
      refererPage: embedAbs,
      needsSegmentUnwrap: true,
    );
  }

  Map<String, String> _playbackHeaders({
    required String referer,
    required String origin,
  }) {
    return {
      'User-Agent': _ua,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
      'Referer': referer,
      'Origin': origin,
      if (_cookies.isNotEmpty) 'Cookie': _cookieHeader(),
    };
  }

  Future<void> _preflightPlaylist(
    String url,
    Map<String, String> headers, {
    Duration timeout = _normalTimeout,
  }) async {
    debugPrint('[DLHD] Playlist preflight: ${_short(url)}');
    try {
      final response = await _client
          .get(Uri.parse(url), headers: headers)
          .timeout(timeout);
      _storeCookies(response);
      final body = response.body;
      final ok = response.statusCode >= 200 &&
          response.statusCode < 300 &&
          body.contains('#EXTM3U');
      debugPrint(
        '[DLHD] Playlist preflight '
        'status=${response.statusCode} bytes=${body.length} ok=$ok',
      );
      if (!ok) {
        throw StateError(
          'Playlist preflight failed status=${response.statusCode} '
          'body=${body.length > 120 ? body.substring(0, 120) : body}',
        );
      }
    } catch (e) {
      debugPrint('[DLHD] Resolver error: playlist preflight: $e');
      rethrow;
    }
  }

  Future<String> _getHtml(
    String url, {
    required String referer,
    Duration timeout = _normalTimeout,
  }) async {
    final response = await _client
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': _ua,
            'Accept': 'text/html,application/xhtml+xml,*/*',
            'Referer': referer,
            if (_cookies.isNotEmpty) 'Cookie': _cookieHeader(),
          },
        )
        .timeout(timeout);
    _storeCookies(response);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode} for $url');
    }
    return response.body;
  }

  void _storeCookies(http.Response response) {
    final raw = response.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    for (final part in raw.split(',')) {
      final nv = part.split(';').first.trim();
      final eq = nv.indexOf('=');
      if (eq <= 0) continue;
      final name = nv.substring(0, eq).trim();
      final value = nv.substring(eq + 1).trim();
      if (name.isEmpty) continue;
      _cookies[name] = value;
    }
  }

  String _cookieHeader() =>
      _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  static const _fastTimeout = Duration(seconds: 4);
  static const _normalTimeout = Duration(seconds: 12);

  static String? _firstIframeSrc(String html) {
    final re = RegExp(
      r'''<iframe[^>]+src\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    );
    final m = re.firstMatch(html);
    return m?.group(1)?.trim();
  }

  static String? _extractJsStreamUrl(String html) {
    final m = RegExp(r'streamUrl\s*:\s*"((?:\\.|[^"\\])*)"').firstMatch(html);
    if (m != null) {
      return _unescapeJsString(m.group(1)!);
    }
    final m2 = RegExp(r"streamUrl\s*:\s*'((?:\\.|[^'\\])*)'").firstMatch(html);
    if (m2 != null) {
      return _unescapeJsString(m2.group(1)!);
    }
    return _extractM3u8(html);
  }

  static int? _extractTokenExpiresIn(String html) {
    final m = RegExp(r'tokenExpiresIn\s*:\s*(\d+)').firstMatch(html);
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  static String? _extractM3u8(String html) {
    final re = RegExp(
      r'''https?://[^\s"'<>\\]+?\.m3u8[^\s"'<>\\]*''',
      caseSensitive: false,
    );
    final m = re.firstMatch(html);
    if (m == null) return null;
    return _unescapeJsString(m.group(0)!);
  }

  static String _unescapeJsString(String raw) {
    return raw
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\\/', '/')
        .replaceAll(r'\\', r'\');
  }

  static bool _looksLikeHls(String url) {
    final lower = url.toLowerCase();
    return lower.contains('.m3u8') || lower.contains('mpegurl');
  }

  static String _absolutize(String maybeRelative, String baseUrl) {
    final trimmed = maybeRelative.trim();
    if (trimmed.startsWith('//')) return 'https:$trimmed';
    final base = Uri.parse(baseUrl);
    return base.resolve(trimmed).toString();
  }

  static String? _originOf(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  static String _short(String url) {
    if (url.length <= 96) return url;
    return '${url.substring(0, 96)}…';
  }

  void dispose() {
    _client.close();
  }
}
