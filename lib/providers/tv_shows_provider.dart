import 'dart:async';

import 'package:flutter/foundation.dart';
import '../models/tv_show.dart';
import '../services/xtream_service.dart';
import 'beenar/beenar_catalogue.dart';
import 'beenar/beenar_provider.dart';
import 'beenar/models/beenar_content.dart';
import 'kurdfilm/kurdfilm_catalogue.dart';
import 'kurdfilm/kurdfilm_provider.dart';
import 'kurdfilm/models/kurdfilm_content.dart';
import 'settings_provider.dart';

enum TvShowsStatus { initial, loading, success, error }

class TvShowsProvider extends ChangeNotifier {
  final XtreamService _xtreamService = XtreamService();
  final KurdFilmProvider _kurdFilmProvider = KurdFilmProvider();
  final KurdFilmCatalogueMapper _kurdFilmCatalogue = KurdFilmCatalogueMapper();
  final BeenarProvider _beenarProvider = BeenarProvider();
  final BeenarCatalogueMapper _beenarCatalogue = BeenarCatalogueMapper();

  TvShowsStatus _status = TvShowsStatus.initial;
  String? _errorMessage;
  String _contentSource = SettingsProvider.contentSourceFirestore;
  String _catalogProvider = SettingsProvider.catalogProviderKurdFilm;
  int _fetchGeneration = 0;

  List<TvShow> _trendingTvShows = [];
  List<TvShow> _popularTvShows = [];
  List<TvShow> _topRatedTvShows = [];
  List<TvShow> _onTheAirTvShows = [];
  List<TvShow> _kurdishTvShows = [];
  List<TvShow> _animeTvShows = [];
  final Map<String, List<TvShow>> _showsByCategory = {};
  List<String> _categories = [];

  /// Trial preview is disabled; full series catalog is always shown.
  bool _previewLimited = false;

  bool get previewLimited => _previewLimited;

  void setPreviewLimited(bool limited) {
    if (!_previewLimited) return;
    _previewLimited = false;
    notifyListeners();
  }

  void _applyPreviewCap() {
    // Trial preview is disabled so every series category stays visible.
  }

  TvShowsStatus get status => _status;
  String? get errorMessage => _errorMessage;

  List<String> get categories => _categories;
  List<TvShow> showsInCategory(String category) =>
      _showsByCategory[category] ?? const [];

  List<TvShow> get trendingTvShows => _trendingTvShows;
  List<TvShow> get popularTvShows => _popularTvShows;
  List<TvShow> get topRatedTvShows => _topRatedTvShows;
  List<TvShow> get onTheAirTvShows => _onTheAirTvShows;
  List<TvShow> get kurdishTvShows => _kurdishTvShows;
  List<TvShow> get animeTvShows => _animeTvShows;

  void setContentSource(String source) {
    _contentSource = source;
  }

  void setCatalogProvider(String provider) {
    _catalogProvider = provider;
  }

  Future<List<TvShow>> searchBeenar(String query) async {
    final result = await _beenarProvider.search(query);
    final shows = <TvShow>[];
    const batchSize = 5;
    final items = result.shows;
    for (var i = 0; i < items.length; i += batchSize) {
      final batch = items.skip(i).take(batchSize);
      shows.addAll(await Future.wait(batch.map(_beenarCatalogue.enrichShow)));
    }
    return shows;
  }

  Future<void> fetchAllTvShows({bool force = false}) async {
    if (!force && (_status == TvShowsStatus.loading || _status == TvShowsStatus.success)) {
      return;
    }

    final generation = ++_fetchGeneration;
    _status = TvShowsStatus.loading;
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
      _applyPreviewCap();
      _status = TvShowsStatus.success;
    } catch (e) {
      if (generation != _fetchGeneration) return;
      debugPrint('[TvShowsProvider] Error fetching TV shows: $e');
      _status = TvShowsStatus.error;
      _errorMessage = e.toString();
    }
    if (generation != _fetchGeneration) return;
    notifyListeners();
  }

  Future<void> _fetchFromXtream() async {
    final shows = await _xtreamService.getSeries();
    _showsByCategory.clear();
    _categories = [];

    for (final show in shows) {
      final category = (show.categoryName?.trim().isNotEmpty == true)
          ? show.categoryName!.trim()
          : 'Series';
      _showsByCategory.putIfAbsent(category, () => []).add(show);
      if (!_categories.contains(category)) {
        _categories.add(category);
      }
    }

    _trendingTvShows = [];
    _popularTvShows = [];
    _topRatedTvShows = [];
    _onTheAirTvShows = [];
    _kurdishTvShows = [];
    _animeTvShows = [];
  }

  Future<void> _fetchFromBeenar(int generation) async {
    _showsByCategory.clear();
    _categories = [];
    _popularTvShows = [];
    _topRatedTvShows = [];
    _onTheAirTvShows = [];
    _animeTvShows = [];
    _kurdishTvShows = [];

    final items = await _beenarProvider.fetchAllTvShows();
    if (generation != _fetchGeneration) return;
    if (items.isEmpty) {
      throw Exception('Beenar TV catalogue is unavailable');
    }

    final usedIds = <int>{};
    _trendingTvShows = [
      for (final item in items) _uniqueShow(_beenarCatalogue.placeholderShow(item), usedIds),
    ];
    notifyListeners();
    unawaited(_enrichBeenarShows(items, generation));
  }

  Future<void> _fetchFromTmdb(int generation) async {
    _showsByCategory.clear();
    _categories = [];
    _popularTvShows = [];
    _topRatedTvShows = [];
    _onTheAirTvShows = [];
    _animeTvShows = [];
    _kurdishTvShows = [];

    final items = await _kurdFilmProvider.fetchAllTvShows();
    if (generation != _fetchGeneration) return;
    if (items.isEmpty) {
      throw Exception('KurdFilm TV catalogue is unavailable');
    }

    final usedIds = <int>{};
    _trendingTvShows = [
      for (final item in items) _uniqueShow(_kurdFilmCatalogue.placeholderShow(item), usedIds),
    ];
    notifyListeners();
    unawaited(_enrichShows(items, generation));
  }

  TvShow _uniqueShow(TvShow show, Set<int> usedIds) {
    if (show.id <= 0 || usedIds.add(show.id)) return show;
    final raw = int.tryParse(show.beenarId ?? show.kurdFilmId ?? '')?.abs() ?? show.id.abs();
    return TvShow(
      id: raw == 0 ? -1 : -raw,
      name: show.name,
      overview: show.overview,
      posterPath: show.posterPath,
      backdropPath: show.backdropPath,
      firstAirDate: show.firstAirDate,
      voteAverage: show.voteAverage,
      voteCount: show.voteCount,
      genreIds: show.genreIds,
      genreLabels: show.genreLabels,
      popularity: show.popularity,
      runtimeMinutes: show.runtimeMinutes,
      categoryName: show.categoryName,
      kurdFilmId: show.kurdFilmId,
      beenarId: show.beenarId,
      country: show.country,
    );
  }

  Future<void> _enrichBeenarShows(List<BeenarTitle> items, int generation) async {
    const batchSize = 5;
    for (var i = 0; i < items.length; i += batchSize) {
      if (generation != _fetchGeneration) return;
      final batch = items.skip(i).take(batchSize);
      await Future.wait(batch.map((item) async {
        try {
          final enriched = await _beenarCatalogue.enrichShow(item);
          if (generation != _fetchGeneration) return;
          final index = _trendingTvShows.indexWhere((s) => s.beenarId == item.id);
          if (index < 0) return;
          final clash = enriched.id > 0 &&
              _trendingTvShows.any((s) => s.beenarId != item.id && s.id == enriched.id);
          _trendingTvShows[index] = clash ? _uniqueShow(enriched, {enriched.id}) : enriched;
        } catch (e) {
          debugPrint('[TvShowsProvider] TMDB enrich skipped for Beenar ${item.id}: $e');
        }
      }));
      if (generation != _fetchGeneration) return;
      notifyListeners();
    }
  }

  Future<void> _enrichShows(List<KurdFilmContent> items, int generation) async {
    const batchSize = 5;
    for (var i = 0; i < items.length; i += batchSize) {
      if (generation != _fetchGeneration) return;
      final batch = items.skip(i).take(batchSize);
      await Future.wait(batch.map((item) async {
        try {
          final enriched = await _kurdFilmCatalogue.enrichShow(item);
          if (generation != _fetchGeneration) return;
          final index = _trendingTvShows.indexWhere((s) => s.kurdFilmId == item.id);
          if (index < 0) return;
          final clash = enriched.id > 0 &&
              _trendingTvShows.any((s) => s.kurdFilmId != item.id && s.id == enriched.id);
          _trendingTvShows[index] = clash ? _uniqueShow(enriched, {enriched.id}) : enriched;
        } catch (e) {
          debugPrint('[TvShowsProvider] TMDB enrich skipped for ${item.id}: $e');
        }
      }));
      if (generation != _fetchGeneration) return;
      notifyListeners();
    }
  }

  void reset() {
    _fetchGeneration++;
    _status = TvShowsStatus.initial;
    _trendingTvShows = [];
    _popularTvShows = [];
    _topRatedTvShows = [];
    _onTheAirTvShows = [];
    _kurdishTvShows = [];
    _animeTvShows = [];
    _showsByCategory.clear();
    _categories = [];
    notifyListeners();
  }

  Future<void> retry() async {
    reset();
    await fetchAllTvShows(force: true);
  }
}
