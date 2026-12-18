import 'package:flutter/foundation.dart';

import '../../models/channel.dart';
import 'dlhd_api.dart';
import 'dlhd_channel.dart';
import 'dlhd_config.dart';
import 'dlhd_resolver.dart';

/// Experimental DLHD façade: channel list + play-time resolve.
/// Isolated from Xtream/Firestore providers — merge only at [ChannelsProvider].
class DlhdProvider {
  DlhdProvider({
    DlhdApi? api,
    DlhdResolver? resolver,
  })  : _api = api ?? const DlhdApi(),
        _resolver = resolver ?? DlhdResolver();

  static final DlhdProvider instance = DlhdProvider();

  final DlhdApi _api;
  final DlhdResolver _resolver;
  final Map<String, _CachedResolve> _resolveCache = {};

  List<DlhdChannel> _channels = const [];

  List<DlhdChannel> get channels => _channels;

  static bool isDlhdChannel(Channel channel) {
    if (channel.id.startsWith(kDlhdIdPrefix)) return true;
    if (channel.category.toUpperCase() == kDlhdCategory) return true;
    final stream = channel.stream.toLowerCase();
    return stream.contains('dlive.sx/watch.php?id=') ||
        stream.contains('dembed.top/premiumtv/daddy.php?id=');
  }

  static String? dlhdIdFromWaveChannel(Channel channel) {
    if (channel.id.startsWith(kDlhdIdPrefix)) {
      final id = channel.id.substring(kDlhdIdPrefix.length).trim();
      if (id.isNotEmpty) return id;
    }
    final fromStream = RegExp(
      r'(?:watch\.php\?id=|daddy\.php\?id=)(\d+)',
      caseSensitive: false,
    ).firstMatch(channel.stream)?.group(1);
    return fromStream;
  }

  /// Firestore doc id for an admin-managed DLHD channel.
  static String firestoreDocId(String dlhdId) => '$kDlhdIdPrefix${dlhdId.trim()}';

  Future<List<Channel>> loadAsWaveChannels() async {
    if (!kDlhdEnabled) return const [];
    try {
      _channels = await _api.fetchChannels();
      return _channels.map(_toWaveChannel).toList(growable: false);
    } catch (e) {
      debugPrint('[DLHD] Resolver error: load channels failed: $e');
      return const [];
    }
  }

  Future<DlhdChannel?> getChannel(String id) async {
    if (_channels.isEmpty) {
      _channels = await _api.fetchChannels();
    }
    try {
      return _channels.firstWhere((c) => c.id == id);
    } catch (_) {
      return null;
    }
  }

  /// UI calls this before Media3 — never hardcode temporary .m3u8 URLs.
  Future<DlhdResolvedStream> resolveForWaveChannel(
    Channel channel, {
    bool forceRefresh = false,
  }) async {
    final id = dlhdIdFromWaveChannel(channel);
    if (id == null || id.isEmpty) {
      throw StateError('Not a DLHD channel: ${channel.id}');
    }

    if (!forceRefresh) {
      final cached = _resolveCache[id];
      if (cached != null && !cached.stream.isExpired) {
        debugPrint('[DLHD] Using cached resolve for $id');
        return cached.stream;
      }
    } else {
      _resolveCache.remove(id);
    }

    var dlhd = await getChannel(id);
    dlhd ??= DlhdChannel(
      id: id,
      name: channel.name,
      playerUrl: channel.stream.trim().isNotEmpty
          ? channel.stream
          : '$kDlhdBaseHost/watch.php?id=$id',
      logo: channel.logo,
    );
    final resolved = await _resolver.resolve(dlhd);
    _resolveCache[id] = _CachedResolve(resolved);
    return resolved;
  }

  Channel _toWaveChannel(DlhdChannel c) {
    // Placeholder stream = player page. Real HLS is resolved at play time.
    final category = (c.category ?? kDlhdCategory).trim().isEmpty
        ? kDlhdCategory
        : c.category!.trim();
    return Channel(
      id: c.waveId,
      name: c.name,
      logo: c.logo,
      stream: c.playerUrl,
      category: category,
      kurdishCategory: category,
      isLive: true,
      isActive: true,
      // Negative order so curated channels appear first in Live TV rows
      // (Firestore channels default to order 0).
      order: -1000 + (int.tryParse(c.id) ?? 0),
    );
  }

  void dispose() {
    _resolveCache.clear();
    _resolver.dispose();
  }
}

class _CachedResolve {
  _CachedResolve(this.stream) : cachedAt = DateTime.now();

  final DlhdResolvedStream stream;
  final DateTime cachedAt;
}
