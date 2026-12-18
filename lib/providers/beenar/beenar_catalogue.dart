import '../../models/movie.dart';
import '../../models/tv_show.dart';
import '../../services/tmdb_service.dart';
import 'models/beenar_content.dart';
import 'services/beenar_tmdb_cache.dart';
import 'services/beenar_tmdb_matcher.dart';

/// Beenar decides which titles exist. TMDB fills presentation only when the
/// English title or original title and the release year identify one result.
class BeenarCatalogueMapper {
  BeenarCatalogueMapper({
    TmdbService? tmdb,
    BeenarTmdbMatcher? matcher,
    BeenarTmdbCache? cache,
  })  : _tmdb = tmdb ?? TmdbService(),
        _matcher = matcher ?? BeenarTmdbMatcher(tmdb: tmdb),
        _cache = cache ?? BeenarTmdbCache();

  final TmdbService _tmdb;
  final BeenarTmdbMatcher _matcher;
  final BeenarTmdbCache _cache;

  Movie placeholderMovie(BeenarTitle content) => _movie(content);

  TvShow placeholderShow(BeenarTitle content) => _show(content);

  Future<Movie> enrichMovie(BeenarTitle content) async {
    final key = 'm:${content.id}';
    final cached = await _cache.read(key);
    if (cached != null && _hasPresentation(_detailsOf(cached))) {
      return _movie(content, tmdbId: cached['tmdbId'] as int?, details: _detailsOf(cached));
    }
    if (_cache.isMiss(key)) return _movie(content);
    final matched = await _matcher.matchTitle(content, true);
    if (matched == null) {
      _cache.rememberMiss(key);
      return _movie(content);
    }
    final details = await _tmdb.getMovieDetails(matched);
    if (!_detailsConfirm(details, content, dateKey: 'release_date', titleKey: 'title', originalKey: 'original_title')) {
      _cache.rememberMiss(key);
      return _movie(content);
    }
    await _cache.save(key, {'tmdbId': matched, 'details': _trimmed(details, dateKey: 'release_date')});
    return _movie(content, tmdbId: matched, details: details);
  }

  Future<TvShow> enrichShow(BeenarTitle content) async {
    final key = 't:${content.id}';
    final cached = await _cache.read(key);
    if (cached != null && _hasPresentation(_detailsOf(cached))) {
      return _show(content, tmdbId: cached['tmdbId'] as int?, details: _detailsOf(cached));
    }
    if (_cache.isMiss(key)) return _show(content);
    final matched = await _matcher.matchTitle(content, false);
    if (matched == null) {
      _cache.rememberMiss(key);
      return _show(content);
    }
    final details = await _tmdb.getTvShowDetails(matched);
    if (!_detailsConfirm(details, content, dateKey: 'first_air_date', titleKey: 'name', originalKey: 'original_name')) {
      _cache.rememberMiss(key);
      return _show(content);
    }
    final stored = _trimmed(details, dateKey: 'first_air_date');
    final runtimes = details['episode_run_time'];
    if (runtimes is List && runtimes.isNotEmpty && runtimes.first is num) {
      stored['runtime'] = (runtimes.first as num).toInt();
    }
    await _cache.save(key, {'tmdbId': matched, 'details': stored});
    return _show(content, tmdbId: matched, details: stored);
  }

  bool _hasPresentation(Map<String, dynamic> details) {
    final poster = (details['poster_path'] ?? '').toString().trim();
    final overview = (details['overview'] ?? '').toString().trim();
    return poster.isNotEmpty || overview.isNotEmpty;
  }

  Map<String, dynamic> _detailsOf(Map<String, dynamic> cached) {
    final details = cached['details'];
    if (details is Map) return Map<String, dynamic>.from(details);
    return cached;
  }

  Map<String, dynamic> _trimmed(Map<String, dynamic> details, {required String dateKey}) {
    return {
      'title': details['title'] ?? details['name'],
      'name': details['name'] ?? details['title'],
      'overview': details['overview'],
      'poster_path': details['poster_path'],
      'backdrop_path': details['backdrop_path'],
      dateKey: details[dateKey],
      'release_date': details['release_date'] ?? details[dateKey],
      'first_air_date': details['first_air_date'] ?? details[dateKey],
      'vote_average': details['vote_average'],
      'vote_count': details['vote_count'],
      'popularity': details['popularity'],
      'runtime': details['runtime'],
      'genres': details['genres'],
    };
  }

  bool _detailsConfirm(
    Map<String, dynamic> details,
    BeenarTitle content, {
    required String dateKey,
    required String titleKey,
    required String originalKey,
  }) {
    if (details.isEmpty) return false;
    final wanted = beenarTitleKey(content.name);
    final names = [details[titleKey], details[originalKey]]
        .map((value) => beenarTitleKey((value ?? '').toString()))
        .where((value) => value.isNotEmpty);
    if (!names.contains(wanted)) return false;
    final date = (details[dateKey] ?? '').toString();
    if (content.year != null && content.year!.isNotEmpty) {
      if (date.length < 4 || date.substring(0, 4) != content.year) return false;
    }
    return true;
  }

  Movie _movie(
    BeenarTitle content, {
    int? tmdbId,
    Map<String, dynamic> details = const {},
  }) {
    final vote = details['vote_average'];
    return Movie.fromBeenar({
      if (tmdbId != null) 'tmdbId': tmdbId,
      'id': _absId(content.id),
      'beenarId': content.id,
      'title': _text(details['title'], content.name),
      'overview': _text(details['overview'], content.overview ?? ''),
      'poster_path': _art(details['poster_path']?.toString(), content.poster),
      'backdrop_path': _art(details['backdrop_path']?.toString(), content.backdrop, content.poster),
      'release_date': _text(details['release_date'], content.year ?? ''),
      'vote_average': vote is num && vote > 0 ? vote.toDouble() : 0,
      'vote_count': (details['vote_count'] as num?)?.toInt() ?? 0,
      'popularity': (details['popularity'] as num?)?.toDouble() ?? 0,
      'runtime': (details['runtime'] as num?)?.toInt() ?? 0,
      'genre_ids': _genreIds(details['genres']),
      'genre_names': _genreNames(details['genres'], content),
      'country': content.country,
    });
  }

  TvShow _show(
    BeenarTitle content, {
    int? tmdbId,
    Map<String, dynamic> details = const {},
  }) {
    final vote = details['vote_average'];
    final runtime = details['runtime'] ?? _firstRuntime(details['episode_run_time']);
    return TvShow.fromBeenar({
      if (tmdbId != null) 'tmdbId': tmdbId,
      'id': _absId(content.id),
      'beenarId': content.id,
      'title': _text(details['name'] ?? details['title'], content.name),
      'overview': _text(details['overview'], content.overview ?? ''),
      'poster_path': _art(details['poster_path']?.toString(), content.poster),
      'backdrop_path': _art(details['backdrop_path']?.toString(), content.backdrop, content.poster),
      'release_date': _text(details['first_air_date'] ?? details['release_date'], content.year ?? ''),
      'vote_average': vote is num && vote > 0 ? vote.toDouble() : 0,
      'vote_count': (details['vote_count'] as num?)?.toInt() ?? 0,
      'popularity': (details['popularity'] as num?)?.toDouble() ?? 0,
      'runtime': runtime is num ? runtime.toInt() : 0,
      'genre_ids': _genreIds(details['genres']),
      'genre_names': _genreNames(details['genres'], content),
      'country': content.country,
    });
  }

  List<String> _genreNames(dynamic raw, BeenarTitle content) {
    if (raw is List) {
      final names = <String>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final name = (item['name'] ?? '').toString().trim();
        if (name.isNotEmpty) names.add(name);
      }
      if (names.isNotEmpty) return names;
    }
    return content.genres;
  }

  List<int> _genreIds(dynamic raw) {
    if (raw is! List) return const [];
    final ids = <int>[];
    for (final item in raw) {
      if (item is Map && item['id'] is int) ids.add(item['id'] as int);
    }
    return ids;
  }

  String _art(String? primary, [String? fallback, String? last]) {
    for (final raw in [primary, fallback, last]) {
      final value = raw?.trim() ?? '';
      if (value.isEmpty) continue;
      if (value.startsWith('http') || value.startsWith('//')) {
        final url = TmdbService.getImageUrl(value);
        if (url.isNotEmpty) return url;
        continue;
      }
      final beenarStorage = value.contains('storage') || value.contains('media-images');
      if (value.startsWith('/') && !beenarStorage) {
        final url = TmdbService.getImageUrl(value);
        if (url.isNotEmpty) return url;
        continue;
      }
      final absolute = beenarAssetUrl(value);
      if (absolute != null && absolute.isNotEmpty) return absolute;
    }
    return '';
  }

  String _text(dynamic preferred, String fallback) {
    final value = preferred?.toString().trim() ?? '';
    return value.isEmpty ? fallback : value;
  }

  int? _firstRuntime(dynamic raw) {
    if (raw is List && raw.isNotEmpty && raw.first is num) {
      return (raw.first as num).toInt();
    }
    return null;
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
