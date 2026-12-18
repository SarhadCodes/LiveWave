import 'package:shared_preferences/shared_preferences.dart';

/// Remembers which live channels need the HEVC player.
/// Channels that are not listed play on Standard.
class LiveEngineMemory {
  static const _key = 'live_tv_hevc_channel_ids';

  static Future<Set<String>> load() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_key)?.toSet() ?? <String>{};
  }

  static Future<void> save(Set<String> channelIds) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = channelIds.where((id) => id.trim().isNotEmpty).toList()..sort();
    await prefs.setStringList(_key, ids);
  }
}
