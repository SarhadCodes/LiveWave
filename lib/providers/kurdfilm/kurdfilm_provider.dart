import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models/kurdfilm_content.dart';

class KurdFilmProvider {
  static const String baseUrl = 'https://app.kurdfilm.krd/api';
  static const String siteOrigin = 'https://kurdfilm.krd';
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static Map<String, String> get defaultHeaders => {
        'User-Agent': userAgent,
        'Referer': '$siteOrigin/',
        'Origin': siteOrigin,
        'Accept': 'application/json, text/plain, */*',
      };

  KurdFilmProvider({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, String> _headers = defaultHeaders;

  Future<List<KurdFilmContent>> fetchAllMovies({int maxPages = 15}) {
    return _fetchAll('movies', maxPages);
  }

  Future<List<KurdFilmContent>> fetchAllTvShows({int maxPages = 15}) {
    return _fetchAll('tvshows', maxPages);
  }

  Future<List<KurdFilmContent>> _fetchAll(String path, int maxPages) async {
    final all = <KurdFilmContent>[];
    final seen = <String>{};
    var page = 1;
    var lastPage = 1;
    while (page <= lastPage && page <= maxPages) {
      try {
        final response = await _client.get(
          Uri.parse('$baseUrl/$path?page=$page'),
          headers: _headers,
        );
        if (response.statusCode != 200) break;
        final json = jsonDecode(response.body);
        if (json is! Map) break;
        final data = json['data'];
        if (data is! List || data.isEmpty) break;
        for (final raw in data) {
          if (raw is! Map) continue;
          final item = KurdFilmContent.fromJson(Map<String, dynamic>.from(raw));
          if (item.id.isEmpty || !seen.add(item.id)) continue;
          all.add(item);
        }
        final meta = json['meta'];
        if (meta is Map && meta['last_page'] is num) {
          lastPage = (meta['last_page'] as num).toInt();
        } else {
          break;
        }
      } catch (_) {
        break;
      }
      page++;
    }
    return all;
  }

  Future<List<KurdFilmContent>> fetchMovies(int page) async {
    try {
      final response = await _client.get(
        Uri.parse('$baseUrl/movies?page=$page'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        return (json['data'] as List)
            .map((i) => KurdFilmContent.fromJson(i as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      return [];
    }
    return [];
  }

  Future<List<KurdFilmContent>> fetchTvShows(int page) async {
    try {
      final response = await _client.get(
        Uri.parse('$baseUrl/tvshows?page=$page'),
        headers: _headers,
      );
      if (response.statusCode == 200) {
        final json = jsonDecode(response.body);
        return (json['data'] as List)
            .map((i) => KurdFilmContent.fromJson(i as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {
      return [];
    }
    return [];
  }

  Future<Map<String, dynamic>?> fetchMovieDetail(String id) async {
    return _fetchDetail('movies', id);
  }

  Future<Map<String, dynamic>?> fetchTvShowDetail(String id) async {
    return _fetchDetail('tvshows', id);
  }

  Future<Map<String, dynamic>?> _fetchDetail(String path, String id) async {
    try {
      final response = await _client.get(
        Uri.parse('$baseUrl/$path/$id'),
        headers: _headers,
      );
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body);
      if (json is Map<String, dynamic>) {
        final data = json['data'];
        if (data is Map<String, dynamic>) return data;
        return json;
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}
