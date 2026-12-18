import '../../models/movie.dart';
import '../../models/tv_show.dart';
import '../../services/tmdb_service.dart';
import 'models/kurdfilm_content.dart';
import 'services/kurdfilm_tmdb_matcher.dart';

/// Turns a KurdFilm catalogue entry into a Wave movie or show.
///
/// KurdFilm decides that the title exists. TMDB only fills artwork and
/// metadata when the id is supplied or the title and year match exactly once.
class KurdFilmCatalogueMapper {
  KurdFilmCatalogueMapper({
    TmdbService? tmdb,
    KurdFilmTMDBMatcher? matcher,
  })  : _tmdb = tmdb ?? TmdbService(),
        _matcher = matcher ?? KurdFilmTMDBMatcher();

  final TmdbService _tmdb;
  final KurdFilmTMDBMatcher _matcher;

  Movie placeholderMovie(KurdFilmContent content) {
    return _movie(content, tmdbId: _suppliedId(content));
  }

  TvShow placeholderShow(KurdFilmContent content) {
    return _show(content, tmdbId: _suppliedId(content));
  }

  Future<Movie> enrichMovie(KurdFilmContent content) async {
    final supplied = _suppliedId(content);
    if (supplied != null) {
      final details = await _tmdb.getMovieDetails(supplied);
      return _movie(content, tmdbId: supplied, details: details);
    }
    final searched = await _matcher.matchContent(content, true);
    if (searched == null) return _movie(content);
    final details = await _tmdb.getMovieDetails(searched);
    if (!_detailsConfirm(details, content, dateKey: 'release_date', titleKey: 'title')) {
      return _movie(content);
    }
    return _movie(content, tmdbId: searched, details: details);
  }

  Future<TvShow> enrichShow(KurdFilmContent content) async {
    final supplied = _suppliedId(content);
    if (supplied != null) {
      final details = await _tmdb.getTvShowDetails(supplied);
      return _show(content, tmdbId: supplied, details: details);
    }
    final searched = await _matcher.matchContent(content, false);
    if (searched == null) return _show(content);
    final details = await _tmdb.getTvShowDetails(searched);
    if (!_detailsConfirm(details, content, dateKey: 'first_air_date', titleKey: 'name')) {
      return _show(content);
    }
    return _show(content, tmdbId: searched, details: details);
  }

  int? _suppliedId(KurdFilmContent content) {
    final id = content.tmdbId;
    if (id == null || id <= 0) return null;
    return id;
  }

  bool _detailsConfirm(
    Map<String, dynamic> details,
    KurdFilmContent content, {
    required String dateKey,
    required String titleKey,
  }) {
    if (details.isEmpty) return false;
    final title = (details[titleKey] ?? '').toString().toLowerCase().trim();
    if (title != content.title.toLowerCase().trim()) return false;
    final date = (details[dateKey] ?? '').toString();
    if (content.year != null && date.length >= 4 && date.substring(0, 4) != content.year) {
      return false;
    }
    return true;
  }

  Movie _movie(
    KurdFilmContent content, {
    int? tmdbId,
    Map<String, dynamic> details = const {},
  }) {
    final vote = details['vote_average'];
    return Movie.fromKurdFilm({
      if (tmdbId != null) 'tmdbId': tmdbId,
      if (tmdbId == null) 'id': _absId(content.id),
      'kurdFilmId': content.id,
      'title': _text(details['title'], content.title),
      'overview': (details['overview'] ?? '').toString(),
      'poster_path': _art(details['poster_path']?.toString(), content.poster),
      'backdrop_path': _art(details['backdrop_path']?.toString(), content.cover, content.poster),
      'release_date': _text(details['release_date'], content.year ?? ''),
      'vote_average': vote is num && vote > 0 ? vote.toDouble() : content.rating,
      'vote_count': (details['vote_count'] as num?)?.toInt() ?? 0,
      'popularity': (details['popularity'] as num?)?.toDouble() ?? 0,
      'runtime': (details['runtime'] as num?)?.toInt() ?? 0,
      'genre_ids': _genreIds(details['genres'], content, Movie.genreIdForName),
      'genre_names': _genreNames(details['genres'], content),
    });
  }

  TvShow _show(
    KurdFilmContent content, {
    int? tmdbId,
    Map<String, dynamic> details = const {},
  }) {
    final vote = details['vote_average'];
    return TvShow.fromKurdFilm({
      if (tmdbId != null) 'tmdbId': tmdbId,
      if (tmdbId == null) 'id': _absId(content.id),
      'kurdFilmId': content.id,
      'title': _text(details['name'], content.title),
      'overview': (details['overview'] ?? '').toString(),
      'poster_path': _art(details['poster_path']?.toString(), content.poster),
      'backdrop_path': _art(details['backdrop_path']?.toString(), content.cover, content.poster),
      'release_date': _text(details['first_air_date'], content.year ?? ''),
      'vote_average': vote is num && vote > 0 ? vote.toDouble() : content.rating,
      'vote_count': (details['vote_count'] as num?)?.toInt() ?? 0,
      'popularity': (details['popularity'] as num?)?.toDouble() ?? 0,
      'runtime': _firstRuntime(details['episode_run_time']),
      'genre_ids': _genreIds(details['genres'], content, _tvGenreId),
      'genre_names': _genreNames(details['genres'], content),
    });
  }

  List<String> _genreNames(dynamic raw, KurdFilmContent content) {
    if (raw is List) {
      final names = <String>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        if (name.isNotEmpty) names.add(name);
      }
      if (names.isNotEmpty) return names;
    }
    return content.genres.map((name) => name.trim()).where((name) => name.isNotEmpty).toList();
  }

  List<int> _genreIds(
    dynamic raw,
    KurdFilmContent content,
    int? Function(String name) lookup,
  ) {
    if (raw is List) {
      final ids = <int>[];
      for (final item in raw) {
        if (item is Map && item['id'] is int) ids.add(item['id'] as int);
      }
      if (ids.isNotEmpty) return ids;
    }
    return content.genres.map(lookup).whereType<int>().toList();
  }

  int _firstRuntime(dynamic raw) {
    if (raw is List && raw.isNotEmpty && raw.first is num) {
      return (raw.first as num).toInt();
    }
    if (raw is num) return raw.toInt();
    return 0;
  }

  int? _tvGenreId(String name) {
    for (final entry in TvShow.genreMap.entries) {
      if (entry.value.toLowerCase() == name.toLowerCase()) return entry.key;
    }
    return null;
  }

  String _art(String? primary, [String? fallback, String? last]) {
    for (final raw in [primary, fallback, last]) {
      if (raw == null || raw.trim().isEmpty) continue;
      final url = TmdbService.getImageUrl(raw);
      if (url.isNotEmpty) return url;
    }
    return '';
  }

  String _text(dynamic preferred, String fallback) {
    final value = preferred?.toString().trim() ?? '';
    return value.isEmpty ? fallback : value;
  }

  int _absId(String raw) {
    final parsed = int.tryParse(raw);
    if (parsed == null || parsed == 0) {
      final hash = raw.hashCode.abs();
      return hash == 0 ? 1 : hash;
    }
    return parsed.abs();
  }
}
