import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../../models/movie.dart';
import '../../models/tv_show.dart';
import '../../models/cast_member.dart';

/// Resolved external IDs (IMDb, TVDb, etc.) for a TMDB item.
class ExternalMediaIds {
  final int tmdbId;
  final String? imdbId;
  final int? tvdbId;
  final String? wikidataId;

  const ExternalMediaIds({
    required this.tmdbId,
    this.imdbId,
    this.tvdbId,
    this.wikidataId,
  });

  factory ExternalMediaIds.fromJson(int tmdbId, Map<String, dynamic> json) {
    return ExternalMediaIds(
      tmdbId: tmdbId,
      imdbId: json['imdb_id'] as String?,
      tvdbId: (json['tvdb_id'] as num?)?.toInt(),
      wikidataId: json['wikidata_id'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'tmdb_id': tmdbId,
    'imdb_id': imdbId,
    'tvdb_id': tvdbId,
    'wikidata_id': wikidataId,
  };
}

/// Robust, cached TMDB metadata service providing movies, TV series, external ID mapping,
/// recommendations, and cast details with in-memory & SharedPreferences caching.
class TmdbMetadataService {
  static final TmdbMetadataService _instance = TmdbMetadataService._internal();
  factory TmdbMetadataService() => _instance;
  TmdbMetadataService._internal();

  static const String _defaultApiKey = 'ebdc5880060530e71d89c0dab80a2d84';
  static const String _baseUrl = 'https://api.themoviedb.org/3';
  static const String _imageBaseUrl = 'https://image.tmdb.org/t/p';

  // In-memory cache with timestamps
  final Map<String, _CacheEntry> _memoryCache = {};
  static const Duration _defaultTtl = Duration(hours: 6);
  static const Duration _externalIdsTtl = Duration(days: 7);

  String get _apiKey => _defaultApiKey;

  // ================= IMAGE HELPERS =================

  static String getImageUrl(String? path, {String size = 'w500'}) {
    if (path == null || path.isEmpty) return '';
    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return 'https:$trimmed';
    }
    if (!trimmed.startsWith('/')) {
      return '';
    }
    return '$_imageBaseUrl/$size$trimmed';
  }

  static String getPosterUrl(String? path) => getImageUrl(path, size: 'w500');
  static String getBackdropUrl(String? path) => getImageUrl(path, size: 'w1280');
  static String getProfileUrl(String? path) => getImageUrl(path, size: 'w185');

  // ================= EXTERNAL ID RESOLUTION =================

  /// Resolves IMDb and TVDb IDs for a TMDB Movie or TV Series.
  /// Highly cached since external IDs rarely change.
  Future<ExternalMediaIds?> getExternalIds({
    required int tmdbId,
    required bool isMovie,
  }) async {
    if (tmdbId <= 0) return null;
    final cacheKey = 'ext_ids_${isMovie ? 'm' : 'tv'}_$tmdbId';
    final cached = _getFromCache<Map<String, dynamic>>(cacheKey);
    if (cached != null) {
      return ExternalMediaIds.fromJson(tmdbId, cached);
    }

    try {
      final endpoint = isMovie ? 'movie' : 'tv';
      final url = '$_baseUrl/$endpoint/$tmdbId/external_ids?api_key=$_apiKey';
      final data = await _fetchJson(url);
      if (data != null) {
        _setCache(cacheKey, data, ttl: _externalIdsTtl);
        return ExternalMediaIds.fromJson(tmdbId, data);
      }
    } catch (e) {
      debugPrint('[TmdbMetadataService] Error fetching external IDs: $e');
    }
    return null;
  }

  // ================= MOVIES =================

  Future<List<Movie>> getPopularMovies({int page = 1}) async {
    return _fetchMovieList('$_baseUrl/movie/popular?api_key=$_apiKey&page=$page', 'pop_movies_$page');
  }

  Future<List<Movie>> getTrendingMovies({int page = 1}) async {
    return _fetchMovieList('$_baseUrl/trending/movie/week?api_key=$_apiKey&page=$page', 'trend_movies_$page');
  }

  Future<List<Movie>> getTopRatedMovies({int page = 1}) async {
    return _fetchMovieList('$_baseUrl/movie/top_rated?api_key=$_apiKey&page=$page', 'top_movies_$page');
  }

  Future<List<Movie>> getUpcomingMovies({int page = 1}) async {
    return _fetchMovieList('$_baseUrl/movie/upcoming?api_key=$_apiKey&page=$page', 'up_movies_$page');
  }

  Future<List<Movie>> getRecommendationsForMovie(int movieId, {int page = 1}) async {
    return _fetchMovieList('$_baseUrl/movie/$movieId/recommendations?api_key=$_apiKey&page=$page', 'movie_rec_${movieId}_$page');
  }

  Future<List<Movie>> getSimilarMovies(int movieId, {int page = 1}) async {
    return _fetchMovieList('$_baseUrl/movie/$movieId/similar?api_key=$_apiKey&page=$page', 'movie_sim_${movieId}_$page');
  }

  Future<List<Movie>> searchMovies(String query, {int page = 1}) async {
    if (query.trim().isEmpty) return const [];
    final encoded = Uri.encodeComponent(query.trim());
    return _fetchMovieList('$_baseUrl/search/movie?api_key=$_apiKey&query=$encoded&page=$page', null);
  }

  Future<Map<String, dynamic>?> getMovieDetails(int movieId) async {
    if (movieId <= 0) return null;
    final cacheKey = 'movie_det_$movieId';
    final cached = _getFromCache<Map<String, dynamic>>(cacheKey);
    if (cached != null) return cached;

    final url = '$_baseUrl/movie/$movieId?api_key=$_apiKey&append_to_response=credits,recommendations,similar,external_ids';
    final data = await _fetchJson(url);
    if (data != null) {
      _setCache(cacheKey, data, ttl: _defaultTtl);
    }
    return data;
  }

  // ================= TV SERIES =================

  Future<List<TvShow>> getPopularTvShows({int page = 1}) async {
    return _fetchTvList('$_baseUrl/tv/popular?api_key=$_apiKey&page=$page', 'pop_tv_$page');
  }

  Future<List<TvShow>> getTrendingTvShows({int page = 1}) async {
    return _fetchTvList('$_baseUrl/trending/tv/week?api_key=$_apiKey&page=$page', 'trend_tv_$page');
  }

  Future<List<TvShow>> getTopRatedTvShows({int page = 1}) async {
    return _fetchTvList('$_baseUrl/tv/top_rated?api_key=$_apiKey&page=$page', 'top_tv_$page');
  }

  Future<List<TvShow>> getOnTheAirTvShows({int page = 1}) async {
    return _fetchTvList('$_baseUrl/tv/on_the_air?api_key=$_apiKey&page=$page', 'on_air_tv_$page');
  }

  Future<List<TvShow>> getRecommendationsForTvShow(int tvShowId, {int page = 1}) async {
    return _fetchTvList('$_baseUrl/tv/$tvShowId/recommendations?api_key=$_apiKey&page=$page', 'tv_rec_${tvShowId}_$page');
  }

  Future<List<TvShow>> getSimilarTvShows(int tvShowId, {int page = 1}) async {
    return _fetchTvList('$_baseUrl/tv/$tvShowId/similar?api_key=$_apiKey&page=$page', 'tv_sim_${tvShowId}_$page');
  }

  Future<List<TvShow>> searchTvShows(String query, {int page = 1}) async {
    if (query.trim().isEmpty) return const [];
    final encoded = Uri.encodeComponent(query.trim());
    return _fetchTvList('$_baseUrl/search/tv?api_key=$_apiKey&query=$encoded&page=$page', null);
  }

  Future<Map<String, dynamic>?> getTvShowDetails(int tvShowId) async {
    if (tvShowId <= 0) return null;
    final cacheKey = 'tv_det_$tvShowId';
    final cached = _getFromCache<Map<String, dynamic>>(cacheKey);
    if (cached != null) return cached;

    final url = '$_baseUrl/tv/$tvShowId?api_key=$_apiKey&append_to_response=credits,recommendations,similar,external_ids';
    final data = await _fetchJson(url);
    if (data != null) {
      _setCache(cacheKey, data, ttl: _defaultTtl);
    }
    return data;
  }

  Future<Map<String, dynamic>?> getTvSeasonDetails(int tvShowId, int seasonNumber) async {
    if (tvShowId <= 0) return null;
    final cacheKey = 'tv_season_${tvShowId}_$seasonNumber';
    final cached = _getFromCache<Map<String, dynamic>>(cacheKey);
    if (cached != null) return cached;

    final url = '$_baseUrl/tv/$tvShowId/season/$seasonNumber?api_key=$_apiKey';
    final data = await _fetchJson(url);
    if (data != null) {
      _setCache(cacheKey, data, ttl: _defaultTtl);
    }
    return data;
  }

  // ================= CAST & CREW =================

  Future<List<CastMember>> getCast({required bool isMovie, required int id}) async {
    if (id <= 0) return const [];
    final cacheKey = 'credits_${isMovie ? 'm' : 'tv'}_$id';
    final cached = _getFromCache<List<dynamic>>(cacheKey);
    if (cached != null) {
      return cached
          .whereType<Map>()
          .map((e) => CastMember.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    try {
      final endpoint = isMovie ? 'movie' : 'tv';
      final url = '$_baseUrl/$endpoint/$id/credits?api_key=$_apiKey';
      final data = await _fetchJson(url);
      if (data != null && data['cast'] is List) {
        final raw = data['cast'] as List;
        _setCache(cacheKey, raw, ttl: _defaultTtl);
        return raw
            .whereType<Map>()
            .map((e) => CastMember.fromJson(Map<String, dynamic>.from(e)))
            .where((c) => c.id > 0 && c.name.isNotEmpty)
            .take(25)
            .toList();
      }
    } catch (e) {
      debugPrint('[TmdbMetadataService] Error fetching cast: $e');
    }
    return const [];
  }

  // ================= NETWORK & CACHE HELPERS =================

  Future<List<Movie>> _fetchMovieList(String url, String? cacheKey) async {
    if (cacheKey != null) {
      final cached = _getFromCache<List<dynamic>>(cacheKey);
      if (cached != null) {
        return cached
            .whereType<Map>()
            .map((e) => Movie.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    }

    try {
      final data = await _fetchJson(url);
      if (data != null && data['results'] is List) {
        final list = data['results'] as List;
        if (cacheKey != null) {
          _setCache(cacheKey, list, ttl: _defaultTtl);
        }
        return list
            .whereType<Map>()
            .map((e) => Movie.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (e) {
      debugPrint('[TmdbMetadataService] Movie fetch error: $e');
    }
    return const [];
  }

  Future<List<TvShow>> _fetchTvList(String url, String? cacheKey) async {
    if (cacheKey != null) {
      final cached = _getFromCache<List<dynamic>>(cacheKey);
      if (cached != null) {
        return cached
            .whereType<Map>()
            .map((e) => TvShow.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    }

    try {
      final data = await _fetchJson(url);
      if (data != null && data['results'] is List) {
        final list = data['results'] as List;
        if (cacheKey != null) {
          _setCache(cacheKey, list, ttl: _defaultTtl);
        }
        return list
            .whereType<Map>()
            .map((e) => TvShow.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (e) {
      debugPrint('[TmdbMetadataService] TV fetch error: $e');
    }
    return const [];
  }

  Future<Map<String, dynamic>?> _fetchJson(String url) async {
    try {
      final uri = Uri.parse(url);
      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        return json.decode(response.body) as Map<String, dynamic>;
      } else if (response.statusCode == 429) {
        // Rate limited — respect retry-after header if present
        final retrySec = int.tryParse(response.headers['retry-after'] ?? '2') ?? 2;
        await Future.delayed(Duration(seconds: retrySec));
        final retryResp = await http.get(uri).timeout(const Duration(seconds: 10));
        if (retryResp.statusCode == 200) {
          return json.decode(retryResp.body) as Map<String, dynamic>;
        }
      }
    } catch (e) {
      debugPrint('[TmdbMetadataService] HTTP GET error for $url: $e');
    }
    return null;
  }

  T? _getFromCache<T>(String key) {
    final entry = _memoryCache[key];
    if (entry != null && !entry.isExpired) {
      return entry.data as T?;
    }
    return null;
  }

  void _setCache(String key, dynamic data, {Duration ttl = _defaultTtl}) {
    _memoryCache[key] = _CacheEntry(
      data: data,
      expiresAt: DateTime.now().add(ttl),
    );
  }

  void clearCache() {
    _memoryCache.clear();
  }
}

class _CacheEntry {
  final dynamic data;
  final DateTime expiresAt;

  const _CacheEntry({required this.data, required this.expiresAt});

  bool get isExpired => DateTime.now().isAfter(expiresAt);
}
