import 'dart:async';

import 'package:flutter/foundation.dart';
import '../models/movie.dart';
import '../services/telegram_ingest_service.dart';
import '../services/xtream_service.dart';
import 'beenar/beenar_catalogue.dart';
import 'beenar/beenar_provider.dart';
import 'beenar/models/beenar_content.dart';
import 'kurdfilm/kurdfilm_catalogue.dart';
import 'kurdfilm/kurdfilm_provider.dart';
import 'kurdfilm/models/kurdfilm_content.dart';
import 'settings_provider.dart';

enum MoviesStatus { initial, loading, success, error }

class MoviesProvider extends ChangeNotifier {
  final XtreamService _xtreamService = XtreamService();
  final KurdFilmProvider _kurdFilmProvider = KurdFilmProvider();
  final KurdFilmCatalogueMapper _kurdFilmCatalogue = KurdFilmCatalogueMapper();
  final BeenarProvider _beenarProvider = BeenarProvider();
  final BeenarCatalogueMapper _beenarCatalogue = BeenarCatalogueMapper();

  MoviesStatus _status = MoviesStatus.initial;
  String? _errorMessage;
  String _contentSource = SettingsProvider.contentSourceFirestore;
  String _catalogProvider = SettingsProvider.catalogProviderKurdFilm;
  int _fetchGeneration = 0;

  List<Movie> _trendingMovies = [];
  List<Movie> _popularMovies = [];
  List<Movie> _topRatedMovies = [];
  List<Movie> _nowPlayingMovies = [];
  List<Movie> _kurdishMovies = [];
  List<Movie> _animeMovies = [];
  final Map<String, List<Movie>> _moviesByCategory = {};
  List<String> _categories = [];

  /// Trial preview is disabled; full movie catalog is always shown.
  bool _previewLimited = false;

  bool get previewLimited => _previewLimited;

  void setPreviewLimited(bool limited) {
    if (!_previewLimited) return;
    _previewLimited = false;
    notifyListeners();
  }

  void _applyPreviewCap() {
    // Trial preview is disabled so every movie category stays visible.
  }

  MoviesStatus get status => _status;
  String? get errorMessage => _errorMessage;

  List<String> get categories => _categories;
  List<Movie> moviesInCategory(String category) =>
      _moviesByCategory[category] ?? const [];

  List<Movie> get trendingMovies => _trendingMovies;
  List<Movie> get popularMovies => _popularMovies;
  List<Movie> get topRatedMovies => _topRatedMovies;
  List<Movie> get nowPlayingMovies => _nowPlayingMovies;
  List<Movie> get kurdishMovies => _kurdishMovies;
  List<Movie> get animeMovies => _animeMovies;

  void setContentSource(String source) {
    _contentSource = source;
  }

  void setCatalogProvider(String provider) {
    _catalogProvider = provider;
  }

  Future<List<Movie>> searchBeenar(String query) async {
    final result = await _beenarProvider.search(query);
    final movies = <Movie>[];
    const batchSize = 5;
    final items = result.movies;
    for (var i = 0; i < items.length; i += batchSize) {
      final batch = items.skip(i).take(batchSize);
      movies.addAll(await Future.wait(batch.map(_beenarCatalogue.enrichMovie)));
    }
    return movies;
  }

  Future<void> fetchAllMovies({bool force = false}) async {
    if (!force && (_status == MoviesStatus.loading || _status == MoviesStatus.success)) {
      return;
    }

    final generation = ++_fetchGeneration;
    _status = MoviesStatus.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      if (_contentSource == SettingsProvider.contentSourceXtream) {
        await _fetchFromXtream();
      } else if (_catalogProvider == SettingsProvider.catalogProviderBeenar) {
        await _fetchFromBeenar(generation);
      } else {
        await _fetchFromTmdb(generation);
      }
      if (generation != _fetchGeneration) return;
      await _mergeTelegramMovies();
      _applyPreviewCap();
      _status = MoviesStatus.success;
    } catch (e) {
      if (generation != _fetchGeneration) return;
      debugPrint('[MoviesProvider] Error fetching movies: $e');
      _status = MoviesStatus.error;
      _errorMessage = e.toString();
    }
    if (generation != _fetchGeneration) return;
    notifyListeners();
  }

  Future<void> _fetchFromXtream() async {
    final movies = await _xtreamService.getVodMovies();
    _moviesByCategory.clear();
    _categories = [];

    for (final movie in movies) {
      final category = (movie.categoryName?.trim().isNotEmpty == true)
          ? movie.categoryName!.trim()
          : 'Movies';
      _moviesByCategory.putIfAbsent(category, () => []).add(movie);
      if (!_categories.contains(category)) {
        _categories.add(category);
      }
    }

    _trendingMovies = [];
    _popularMovies = [];
    _topRatedMovies = [];
    _nowPlayingMovies = [];
    _kurdishMovies = [];
    _animeMovies = [];
  }

  Future<void> _fetchFromBeenar(int generation) async {
    _moviesByCategory.clear();
    _categories = [];
    _popularMovies = [];
    _topRatedMovies = [];
    _nowPlayingMovies = [];
    _animeMovies = [];
    _kurdishMovies = [];

    final items = await _beenarProvider.fetchAllMovies();
    if (generation != _fetchGeneration) return;
    if (items.isEmpty) {
      throw Exception('Beenar movie catalogue is unavailable');
    }

    final usedIds = <int>{};
    _trendingMovies = [
      for (final item in items) _uniqueMovie(_beenarCatalogue.placeholderMovie(item), usedIds),
    ];
    notifyListeners();
    unawaited(_enrichBeenarMovies(items, generation));
  }

  Future<void> _fetchFromTmdb(int generation) async {
    _moviesByCategory.clear();
    _categories = [];
    _popularMovies = [];
    _topRatedMovies = [];
    _nowPlayingMovies = [];
    _animeMovies = [];
    _kurdishMovies = [];

    final items = await _kurdFilmProvider.fetchAllMovies();
    if (generation != _fetchGeneration) return;
    if (items.isEmpty) {
      throw Exception('KurdFilm movie catalogue is unavailable');
    }

    final usedIds = <int>{};
    _trendingMovies = [
      for (final item in items) _uniqueMovie(_kurdFilmCatalogue.placeholderMovie(item), usedIds),
    ];
    notifyListeners();
    unawaited(_enrichMovies(items, generation));
  }

  Movie _uniqueMovie(Movie movie, Set<int> usedIds) {
    if (movie.id <= 0 || usedIds.add(movie.id)) return movie;
    final raw = int.tryParse(movie.beenarId ?? movie.kurdFilmId ?? '')?.abs() ?? movie.id.abs();
    return Movie(
      id: raw == 0 ? -1 : -raw,
      title: movie.title,
      overview: movie.overview,
      posterPath: movie.posterPath,
      backdropPath: movie.backdropPath,
      releaseDate: movie.releaseDate,
      voteAverage: movie.voteAverage,
      voteCount: movie.voteCount,
      genreIds: movie.genreIds,
      genreLabels: movie.genreLabels,
      popularity: movie.popularity,
      runtimeMinutes: movie.runtimeMinutes,
      categoryName: movie.categoryName,
      kurdFilmId: movie.kurdFilmId,
      beenarId: movie.beenarId,
      country: movie.country,
    );
  }

  Future<void> _enrichBeenarMovies(List<BeenarTitle> items, int generation) async {
    const batchSize = 5;
    for (var i = 0; i < items.length; i += batchSize) {
      if (generation != _fetchGeneration) return;
      final batch = items.skip(i).take(batchSize);
      await Future.wait(batch.map((item) async {
        try {
          final enriched = await _beenarCatalogue.enrichMovie(item);
          if (generation != _fetchGeneration) return;
          final index = _trendingMovies.indexWhere((m) => m.beenarId == item.id);
          if (index < 0) return;
          final clash = enriched.id > 0 &&
              _trendingMovies.any((m) => m.beenarId != item.id && m.id == enriched.id);
          _trendingMovies[index] = clash ? _uniqueMovie(enriched, {enriched.id}) : enriched;
        } catch (e) {
          debugPrint('[MoviesProvider] TMDB enrich skipped for Beenar ${item.id}: $e');
        }
      }));
      if (generation != _fetchGeneration) return;
      notifyListeners();
    }
  }

  Future<void> _enrichMovies(List<KurdFilmContent> items, int generation) async {
    const batchSize = 5;
    for (var i = 0; i < items.length; i += batchSize) {
      if (generation != _fetchGeneration) return;
      final batch = items.skip(i).take(batchSize);
      await Future.wait(batch.map((item) async {
        try {
          final enriched = await _kurdFilmCatalogue.enrichMovie(item);
          if (generation != _fetchGeneration) return;
          final index = _trendingMovies.indexWhere((m) => m.kurdFilmId == item.id);
          if (index < 0) return;
          final current = _trendingMovies[index];
          final clash = enriched.id > 0 &&
              _trendingMovies.any((m) => m.kurdFilmId != item.id && m.id == enriched.id);
          _trendingMovies[index] = clash ? _uniqueMovie(enriched, {enriched.id}) : enriched;
          if (clash && _trendingMovies[index].id == enriched.id) {
            _trendingMovies[index] = current;
          }
        } catch (e) {
          debugPrint('[MoviesProvider] TMDB enrich skipped for ${item.id}: $e');
        }
      }));
      if (generation != _fetchGeneration) return;
      notifyListeners();
    }
  }

  Future<void> _mergeTelegramMovies() async {
    final telegram = await TelegramIngestService.fetchPublished();
    if (telegram.isEmpty) return;
    if (_contentSource == SettingsProvider.contentSourceXtream) {
      _moviesByCategory.putIfAbsent('WAVE', () => []);
      _moviesByCategory['WAVE'] = [...telegram, ..._moviesByCategory['WAVE']!];
      if (!_categories.contains('WAVE')) _categories.insert(0, 'WAVE');
    }
  }

  void reset() {
    _fetchGeneration++;
    _status = MoviesStatus.initial;
    _trendingMovies = [];
    _popularMovies = [];
    _topRatedMovies = [];
    _nowPlayingMovies = [];
    _kurdishMovies = [];
    _animeMovies = [];
    _moviesByCategory.clear();
    _categories = [];
    notifyListeners();
  }

  Future<void> retry() async {
    reset();
    await fetchAllMovies(force: true);
  }
}
