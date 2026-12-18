import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Successful Beenar-to-TMDB matches. A miss stays in memory for this process
/// so opening the catalogue again does not repeat a failed search.
class BeenarTmdbCache {
  BeenarTmdbCache({this.persistent = true});

  final bool persistent;
  final Map<String, Map<String, dynamic>> _memory = {};
  final Set<String> _misses = {};

  bool isMiss(String key) => _misses.contains(key);

  void rememberMiss(String key) => _misses.add(key);

  Future<Map<String, dynamic>?> read(String key) async {
    final cached = _memory[key];
    if (cached != null) return cached;
    if (!persistent) return null;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('beenar_tmdb_$key');
    if (raw == null || raw.isEmpty) return null;
    final json = jsonDecode(raw);
    if (json is! Map) return null;
    final value = Map<String, dynamic>.from(json);
    _memory[key] = value;
    return value;
  }

  Future<void> save(String key, Map<String, dynamic> value) async {
    _memory[key] = value;
    _misses.remove(key);
    if (!persistent) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('beenar_tmdb_$key', jsonEncode(value));
  }
}
