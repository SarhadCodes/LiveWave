import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/cast_member.dart';
import '../models/movie.dart';
import '../models/tv_show.dart';

class PersonFilmography {
  final List<Movie> movies;
  final List<TvShow> tvShows;

  const PersonFilmography({required this.movies, required this.tvShows});
}

class TmdbSearchHit {
  final int id;
  final String title;
  final String originalTitle;
  final String? year;

  const TmdbSearchHit({
    required this.id,
    required this.title,
    this.originalTitle = '',
    this.year,
  });
}

class TmdbService {
  // TODO: Replace with your actual TMDB API key
  static const String _apiKey = 'ebdc5880060530e71d89c0dab80a2d84';
  static const String _baseUrl = 'https://api.themoviedb.org/3';
  static const String _imageBaseUrl = 'https://image.tmdb.org/t/p';

  /// Get full image URL from TMDB path or pass through absolute URLs (Xtream).
  static String getImageUrl(String? path, {String size = 'w500'}) {
    if (path == null || path.isEmpty) {
      return '';
    }
    final trimmed = path.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return _validUrl(trimmed);
    }
    if (trimmed.startsWith('//')) {
      return _validUrl('https:$trimmed');
    }
    // TMDB paths always start with /
    if (!trimmed.startsWith('/')) {
      return '';
    }
    return _validUrl('$_imageBaseUrl/$size$trimmed');
  }

  static String _validUrl(String url) {
    try {
      final uri = Uri.parse(url);
      if (uri.hasScheme && uri.host.isNotEmpty) return url;
    } catch (_) {}
    return '';
  }

  /// Get backdrop image URL (larger size)
  static String getBackdropUrl(String? path) {
    return getImageUrl(path, size: 'w1280');
  }

  /// Get poster image URL
  static String getPosterUrl(String? path) {
    return getImageUrl(path, size: 'w500');
  }

  // ============ MOVIE METHODS ============

  /// Get trending movies (weekly)
  Future<List<Movie>> getTrendingMovies({int page = 1}) async {
    final url = '$_baseUrl/trending/movie/week?api_key=$_apiKey&page=$page';
    return _fetchMovies(url);
  }

  /// Get popular movies
  Future<List<Movie>> getPopularMovies({int page = 1}) async {
    final url = '$_baseUrl/movie/popular?api_key=$_apiKey&page=$page';
    return _fetchMovies(url);
  }

  /// Get top rated movies
  Future<List<Movie>> getTopRatedMovies({int page = 1}) async {
    final url = '$_baseUrl/movie/top_rated?api_key=$_apiKey&page=$page';
    return _fetchMovies(url);
  }

  /// Get now playing movies
  Future<List<Movie>> getNowPlayingMovies({int page = 1}) async {
    final url = '$_baseUrl/movie/now_playing?api_key=$_apiKey&page=$page';
    return _fetchMovies(url);
  }

  /// Get upcoming movies
  Future<List<Movie>> getUpcomingMovies({int page = 1}) async {
    final url = '$_baseUrl/movie/upcoming?api_key=$_apiKey&page=$page';
    return _fetchMovies(url);
  }

  Future<List<TmdbSearchHit>> searchMovieHits(String query) {
    final encodedQuery = Uri.encodeComponent(query);
    return _searchHits(
      '$_baseUrl/search/movie?api_key=$_apiKey&query=$encodedQuery&page=1',
      titleKey: 'title',
      originalKey: 'original_title',
      dateKey: 'release_date',
    );
  }

  Future<List<TmdbSearchHit>> searchTvHits(String query) {
    final encodedQuery = Uri.encodeComponent(query);
    return _searchHits(
      '$_baseUrl/search/tv?api_key=$_apiKey&query=$encodedQuery&page=1',
      titleKey: 'name',
      originalKey: 'original_name',
      dateKey: 'first_air_date',
    );
  }

  Future<List<TmdbSearchHit>> _searchHits(
    String url, {
    required String titleKey,
    required String originalKey,
    required String dateKey,
  }) async {
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) return const [];
      final data = json.decode(response.body);
      if (data is! Map || data['results'] is! List) return const [];
      final hits = <TmdbSearchHit>[];
      for (final raw in data['results'] as List) {
        if (raw is! Map) continue;
        final id = raw['id'];
        if (id is! int || id <= 0) continue;
        final date = (raw[dateKey] ?? '').toString();
        hits.add(TmdbSearchHit(
          id: id,
          title: (raw[titleKey] ?? '').toString(),
          originalTitle: (raw[originalKey] ?? '').toString(),
          year: date.length >= 4 ? date.substring(0, 4) : null,
        ));
      }
      return hits;
    } catch (e) {
      return const [];
    }
  }

  /// Search movies
  Future<List<Movie>> searchMovies(String query, {int page = 1}) async {
    final encodedQuery = Uri.encodeComponent(query);
    final url = '$_baseUrl/search/movie?api_key=$_apiKey&query=$encodedQuery&page=$page';
    return _fetchMovies(url);
  }

  /// Get anime movies
  Future<List<Movie>> getAnimeMovies({int page = 1}) async {
    final url = '$_baseUrl/discover/movie?api_key=$_apiKey&with_genres=16&with_original_language=ja&page=$page';
    return _fetchMovies(url);
  }

  /// Get movie videos (trailers)
  Future<List<Map<String, dynamic>>> getMovieVideos(int movieId) async {
    final url = '$_baseUrl/movie/$movieId/videos?api_key=$_apiKey';
    return _fetchVideos(url);
  }

  // ============ TV SHOW METHODS ============

  /// Get trending TV shows (weekly)
  Future<List<TvShow>> getTrendingTvShows({int page = 1}) async {
    final url = '$_baseUrl/trending/tv/week?api_key=$_apiKey&page=$page';
    return _fetchTvShows(url);
  }

  /// Get popular TV shows
  Future<List<TvShow>> getPopularTvShows({int page = 1}) async {
    final url = '$_baseUrl/tv/popular?api_key=$_apiKey&page=$page';
    return _fetchTvShows(url);
  }

  /// Get top rated TV shows
  Future<List<TvShow>> getTopRatedTvShows({int page = 1}) async {
    final url = '$_baseUrl/tv/top_rated?api_key=$_apiKey&page=$page';
    return _fetchTvShows(url);
  }

  /// Get on the air TV shows
  Future<List<TvShow>> getOnTheAirTvShows({int page = 1}) async {
    final url = '$_baseUrl/tv/on_the_air?api_key=$_apiKey&page=$page';
    return _fetchTvShows(url);
  }

  /// Search TV shows
  Future<List<TvShow>> searchTvShows(String query, {int page = 1}) async {
    final encodedQuery = Uri.encodeComponent(query);
    final url = '$_baseUrl/search/tv?api_key=$_apiKey&query=$encodedQuery&page=$page';
    return _fetchTvShows(url);
  }

  /// Get anime TV shows
  Future<List<TvShow>> getAnimeTvShows({int page = 1}) async {
    final url = '$_baseUrl/discover/tv?api_key=$_apiKey&with_genres=16&with_original_language=ja&page=$page';
    return _fetchTvShows(url);
  }

  /// Get TV show videos (trailers)
  Future<List<Map<String, dynamic>>> getTvShowVideos(int tvShowId) async {
    final url = '$_baseUrl/tv/$tvShowId/videos?api_key=$_apiKey';
    return _fetchVideos(url);
  }

  /// Full movie record used to enrich a KurdFilm title with artwork and metadata.
  Future<Map<String, dynamic>> getMovieDetails(int movieId) async {
    if (movieId <= 0) return {};
    try {
      final url = '$_baseUrl/movie/$movieId?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        return json.decode(response.body) as Map<String, dynamic>;
      }
      return {};
    } catch (e) {
      return {};
    }
  }

  /// Get TV show full details (seasons, episodes counts, etc.)
  Future<Map<String, dynamic>> getTvShowDetails(int tvShowId) async {
    try {
      final url = '$_baseUrl/tv/$tvShowId?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return {};
    } catch (e) {
      return {};
    }
  }

  /// Get TV show season details (episodes)
  Future<Map<String, dynamic>> getTvSeasonDetails(int tvShowId, int seasonNumber) async {
    try {
      final url = '$_baseUrl/tv/$tvShowId/season/$seasonNumber?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return {};
    } catch (e) {
      return {};
    }
  }

  /// First billed director, when TMDB credits include one.
  Future<String?> getDirector({required bool isMovie, required int id}) async {
    if (id <= 0) return null;
    try {
      final kind = isMovie ? 'movie' : 'tv';
      final url = '$_baseUrl/$kind/$id/credits?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) return null;
      final data = json.decode(response.body);
      if (data is! Map || data['crew'] is! List) return null;
      for (final raw in data['crew'] as List) {
        if (raw is! Map) continue;
        final job = (raw['job'] ?? '').toString();
        final name = (raw['name'] ?? '').toString().trim();
        if (job == 'Director' && name.isNotEmpty) return name;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Movie or TV billed cast (acting credits only).
  Future<List<CastMember>> getCast({required bool isMovie, required int id}) async {
    if (id <= 0) return const [];
    try {
      final kind = isMovie ? 'movie' : 'tv';
      final url = '$_baseUrl/$kind/$id/credits?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) return const [];
      final data = json.decode(response.body) as Map<String, dynamic>;
      final raw = data['cast'] as List<dynamic>? ?? const [];
      return raw
          .whereType<Map>()
          .map((e) => CastMember.fromJson(Map<String, dynamic>.from(e)))
          .where((c) => c.id > 0 && c.name.isNotEmpty)
          .take(20)
          .toList();
    } catch (e) {
      debugPrint('[TmdbService] credits error: $e');
      return const [];
    }
  }

  Future<Map<String, dynamic>> getPersonDetails(int personId) async {
    if (personId <= 0) return {};
    try {
      final url = '$_baseUrl/person/$personId?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        return json.decode(response.body) as Map<String, dynamic>;
      }
      return {};
    } catch (e) {
      return {};
    }
  }

  /// Movies and TV shows this person acted in, sorted by popularity.
  Future<PersonFilmography> getPersonFilmography(int personId) async {
    if (personId <= 0) {
      return const PersonFilmography(movies: [], tvShows: []);
    }
    try {
      final url = '$_baseUrl/person/$personId/combined_credits?api_key=$_apiKey';
      final response = await http.get(Uri.parse(url));
      if (response.statusCode != 200) {
        return const PersonFilmography(movies: [], tvShows: []);
      }
      final data = json.decode(response.body) as Map<String, dynamic>;
      final raw = data['cast'] as List<dynamic>? ?? const [];

      final movies = <int, Movie>{};
      final shows = <int, TvShow>{};

      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final mediaType = (map['media_type'] ?? '').toString();
        final id = (map['id'] as num?)?.toInt();
        if (id == null || id <= 0) continue;
        if (map['adult'] == true) continue;

        if (mediaType == 'movie') {
          try {
            final movie = Movie.fromJson(map);
            if (movie.title.isEmpty) continue;
            final existing = movies[id];
            if (existing == null || movie.popularity > existing.popularity) {
              movies[id] = movie;
            }
          } catch (_) {}
        } else if (mediaType == 'tv') {
          try {
            final show = TvShow.fromJson(map);
            if (show.name.isEmpty) continue;
            final existing = shows[id];
            if (existing == null || show.popularity > existing.popularity) {
              shows[id] = show;
            }
          } catch (_) {}
        }
      }

      final movieList = movies.values.toList()
        ..sort((a, b) => b.popularity.compareTo(a.popularity));
      final showList = shows.values.toList()
        ..sort((a, b) => b.popularity.compareTo(a.popularity));

      return PersonFilmography(
        movies: movieList.take(40).toList(),
        tvShows: showList.take(40).toList(),
      );
    } catch (e) {
      debugPrint('[TmdbService] person credits error: $e');
      return const PersonFilmography(movies: [], tvShows: []);
    }
  }

  // ============ LIST METHODS ============

  /// Get items from a custom TMDB list (supports pagination)
  Future<Map<String, List<dynamic>>> getListItems(String listId) async {
    final List<Movie> movies = [];
    final List<TvShow> tvShows = [];
    int currentPage = 1;
    int totalPages = 1;

    try {
      do {
        final url = '$_baseUrl/list/$listId?api_key=$_apiKey&page=$currentPage';
        final response = await http.get(Uri.parse(url));
        
        if (response.statusCode == 200) {
          final data = json.decode(response.body);
          final items = data['items'] as List<dynamic>;
          totalPages = data['total_pages'] ?? 1;
          
          debugPrint('[TmdbService] List $listId Page $currentPage/$totalPages contains ${items.length} items');
          
          for (final item in items) {
            try {
              final mediaType = item['media_type']?.toString().toLowerCase();
              final title = item['title']?.toString();
              final name = item['name']?.toString();
              
              // More robust detection: 
              // V3 lists often return movies in a way that can be ambiguous.
              // If we have a 'title', it's almost certainly a movie.
              // If it only has 'name', it's likely a TV show (unless it's a weird V3 response).
              if (mediaType == 'movie' || title != null) {
                movies.add(Movie.fromJson(item));
              } else if (mediaType == 'tv' || name != null) {
                tvShows.add(TvShow.fromJson(item));
              }
            } catch (e) {
              debugPrint('[TmdbService] Error parsing list item: $e');
            }
          }
          currentPage++;
        } else {
          break; // Stop if error
        }
      } while (currentPage <= totalPages);

      debugPrint('[TmdbService] Final Filtered: ${movies.length} movies, ${tvShows.length} tvShows');
      
      return {
        'movies': movies,
        'tvShows': tvShows,
      };
    } catch (e) {
      debugPrint('[TmdbService] Global list fetch error: $e');
      return {'movies': [], 'tvShows': []};
    }
  }

  // ============ PRIVATE HELPERS ============

  Future<List<Movie>> _fetchMovies(String url) async {
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final results = data['results'] as List<dynamic>;
        return results.map((json) => Movie.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load movies: ${response.statusCode}');
      }
    } catch (e) {
      throw Exception('Failed to fetch movies: $e');
    }
  }

  Future<List<TvShow>> _fetchTvShows(String url) async {
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final results = data['results'] as List<dynamic>;
        return results.map((json) => TvShow.fromJson(json)).toList();
      } else {
        throw Exception('Failed to load TV shows: ${response.statusCode}');
      }
    } catch (e) {
      throw Exception('Failed to fetch TV shows: $e');
    }
  }

  Future<List<Map<String, dynamic>>> _fetchVideos(String url) async {
    try {
      final response = await http.get(Uri.parse(url));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final results = data['results'] as List<dynamic>;
        return results
            .where((v) => v['site'] == 'YouTube' && v['type'] == 'Trailer')
            .map((v) => {
                  'key': v['key'] as String,
                  'name': v['name'] as String,
                  'type': v['type'] as String,
                })
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }
}
