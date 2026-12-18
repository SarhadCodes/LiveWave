import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'dlhd_channel.dart';
import 'dlhd_config.dart';

/// Loads DLHD channel metadata only (no stream URLs).
class DlhdApi {
  const DlhdApi();

  static const _ua =
      'Mozilla/5.0 (Linux; Android 12; Android TV) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  Future<List<DlhdChannel>> fetchChannels() async {
    debugPrint('[DLHD] Loading channels');
    if (kDlhdUseTestChannelsOnly) {
      final list = kDlhdTestChannels
          .map(DlhdChannel.fromTestMap)
          .where((c) => c.id.isNotEmpty && c.playerUrl.isNotEmpty)
          .toList(growable: false);
      debugPrint('[DLHD] Loaded ${list.length} test channel(s)');
      return list;
    }

    // Dynamic index scrape can be enabled later by setting kDlhdUseTestChannelsOnly=false.
    debugPrint('[DLHD] Dynamic channel index not enabled; falling back to test list');
    return kDlhdTestChannels.map(DlhdChannel.fromTestMap).toList(growable: false);
  }

  /// Build metadata for admin "add by ID". Best-effort title from embed HTML.
  Future<DlhdChannel> lookupById(String rawId) async {
    final id = rawId.trim();
    if (id.isEmpty || !RegExp(r'^\d+$').hasMatch(id)) {
      throw ArgumentError('DLHD id must be numeric');
    }
    final playerUrl = '$kDlhdBaseHost/watch.php?id=$id';
    var name = 'DLHD $id';
    try {
      final embed = Uri.parse('$kDlhdDembedHost/premiumtv/daddy.php?id=$id');
      final res = await http
          .get(
            embed,
            headers: {
              'User-Agent': _ua,
              'Referer': '$kDlhdBaseHost/stream/stream-$id.php',
              'Accept': 'text/html,*/*',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final title = RegExp(
          r'<title[^>]*>([^<]+)</title>',
          caseSensitive: false,
        ).firstMatch(res.body)?.group(1)?.trim();
        if (title != null && title.isNotEmpty && title.toLowerCase() != 'daddy') {
          name = title
              .replaceAll(RegExp(r'\s*[-|].*$'), '')
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          if (name.isEmpty) name = 'DLHD $id';
        }
      }
    } catch (e) {
      debugPrint('[DLHD] lookupById title scrape failed for $id: $e');
    }
    return DlhdChannel(
      id: id,
      name: name,
      playerUrl: playerUrl,
      category: kDlhdCategory,
    );
  }
}
