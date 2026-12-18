import 'dart:convert';

import 'package:http/http.dart' as http;

import 'models/beenar_content.dart';

class BeenarProvider {
  static const String apiRoot = 'https://beenar.net/api';
  static const String siteOrigin = 'https://beenar.net';
  static const int moviePart = 1;
  static const int seriesPart = 2;

  /// The movie catalogue has more than 100 pages. The home rows load the
  /// newest pages; search uses the Beenar search API for the rest.
  static const int moviePageCap = 12;
  static const int seriesPageCap = 21;

  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static Map<String, String> get defaultHeaders => {
        'User-Agent': userAgent,
        'Accept': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Origin': siteOrigin,
        'Referer': '$siteOrigin/',
      };

  BeenarProvider({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Future<BeenarPage> fetchMoviePage(int page) {
    return _fetchCataloguePage(part: moviePart, page: page);
  }

  Future<BeenarPage> fetchTvPage(int page) {
    return _fetchCataloguePage(part: seriesPart, page: page);
  }

  Future<List<BeenarTitle>> fetchAllMovies({int maxPages = moviePageCap}) {
    return _fetchAll(part: moviePart, maxPages: maxPages);
  }

  Future<List<BeenarTitle>> fetchAllTvShows({int maxPages = seriesPageCap}) {
    return _fetchAll(part: seriesPart, maxPages: maxPages);
  }

  Future<BeenarTitle?> fetchMovieDetail(String id) {
    return _fetchDetail('$apiRoot/client/title-show/$id');
  }

  Future<BeenarTitle?> fetchTvShowDetail(String id) async {
    final title = await _fetchDetail('$apiRoot/client/series-show/$id?part=2');
    if (title == null) return null;
    // The show response includes every season, but only the first season
    // comes with its episodes. The rest are loaded by season id.
    final seasons = await Future.wait(title.seasons.map(_withEpisodes));
    seasons.sort((a, b) => a.number.compareTo(b.number));
    return title.copyWith(seasons: seasons);
  }

  Future<List<BeenarEpisode>> fetchSeasonEpisodes(String seasonId) async {
    final trimmed = seasonId.trim();
    if (trimmed.isEmpty) return const [];
    final response = await _client.get(
      Uri.parse('$apiRoot/client/series-season/$trimmed'),
      headers: defaultHeaders,
    );
    if (response.statusCode != 200) return const [];
    final json = jsonDecode(response.body);
    if (json is! Map) return const [];
    final raw = json['episodes'] ?? (json['data'] is Map ? json['data']['episodes'] : null);
    if (raw is! List) return const [];
    final episodes = <BeenarEpisode>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final episode = BeenarEpisode.fromJson(Map<String, dynamic>.from(item));
      if (episode.number <= 0) continue;
      episodes.add(episode);
    }
    episodes.sort((a, b) => a.number.compareTo(b.number));
    return episodes;
  }

  Future<BeenarSeason> _withEpisodes(BeenarSeason season) async {
    if (season.episodes.isNotEmpty) return season;
    final seasonId = season.id;
    if (seasonId == null || seasonId.isEmpty) return season;
    final episodes = await fetchSeasonEpisodes(seasonId);
    if (episodes.isEmpty) return season;
    return season.copyWith(episodes: episodes);
  }

  Future<({List<BeenarTitle> movies, List<BeenarTitle> shows})> search(
    String query, {
    int page = 1,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return (movies: const <BeenarTitle>[], shows: const <BeenarTitle>[]);
    }
    final response = await _client.post(
      Uri.parse('$apiRoot/client/search?page=$page'),
      headers: {
        ...defaultHeaders,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'q': trimmed}),
    );
    if (response.statusCode != 200) {
      return (movies: const <BeenarTitle>[], shows: const <BeenarTitle>[]);
    }
    final json = jsonDecode(response.body);
    if (json is! Map) {
      return (movies: const <BeenarTitle>[], shows: const <BeenarTitle>[]);
    }
    final data = json['data'];
    if (data is! Map) {
      return (movies: const <BeenarTitle>[], shows: const <BeenarTitle>[]);
    }
    return (
      movies: _titlesFromBucket(data['movie']).map((item) => item.copyWith(isSeries: false)).toList(),
      shows: _titlesFromBucket(data['series']).map((item) => item.copyWith(isSeries: true)).toList(),
    );
  }

  Future<({List<BeenarNamedItem> genres, List<BeenarNamedItem> countries})> fetchFilters() async {
    final response = await _client.get(
      Uri.parse('$apiRoot/client/filter-title'),
      headers: defaultHeaders,
    );
    if (response.statusCode != 200) {
      return (genres: const <BeenarNamedItem>[], countries: const <BeenarNamedItem>[]);
    }
    final json = jsonDecode(response.body);
    if (json is! Map) {
      return (genres: const <BeenarNamedItem>[], countries: const <BeenarNamedItem>[]);
    }
    return (
      genres: _namedList(json['genres']),
      countries: _namedList(json['countries']),
    );
  }

  Future<List<BeenarTitle>> _fetchAll({required int part, required int maxPages}) async {
    final all = <BeenarTitle>[];
    final seen = <String>{};
    var page = 1;
    var lastPage = 1;
    while (page <= lastPage && page <= maxPages) {
      final result = await _fetchCataloguePage(part: part, page: page);
      if (result.items.isEmpty) break;
      for (final item in result.items) {
        if (item.id.isEmpty || !seen.add(item.id)) continue;
        all.add(item);
      }
      lastPage = result.lastPage < 1 ? page : result.lastPage;
      if (page >= lastPage) break;
      page++;
    }
    return all;
  }

  Future<BeenarPage> _fetchCataloguePage({required int part, required int page}) async {
    final response = await _client.post(
      Uri.parse('$apiRoot/client/movie'),
      headers: {
        ...defaultHeaders,
        'Content-Type': 'application/json',
      },
      body: jsonEncode({
        'filter_genres': const [],
        'filter_years': const [],
        'filter_name': '',
        'filter_country': null,
        'filter_sort': 'newest',
        'filter_runtime': null,
        'filter_status': null,
        'filter_4k': false,
        'page': page,
        'part': part,
        'type': null,
        'lang': null,
      }),
    );
    if (response.statusCode != 200) {
      return const BeenarPage(items: [], currentPage: 1, lastPage: 1, total: 0);
    }
    final json = jsonDecode(response.body);
    if (json is! Map) {
      return const BeenarPage(items: [], currentPage: 1, lastPage: 1, total: 0);
    }
    final data = json['data'];
    if (data is! Map) {
      return const BeenarPage(items: [], currentPage: 1, lastPage: 1, total: 0);
    }
    final rows = data['data'];
    final items = rows is List ? _titles(rows) : const <BeenarTitle>[];
    return BeenarPage(
      items: items,
      currentPage: (data['current_page'] as num?)?.toInt() ?? page,
      lastPage: (data['last_page'] as num?)?.toInt() ?? page,
      total: (data['total'] as num?)?.toInt() ?? items.length,
    );
  }

  Future<BeenarTitle?> _fetchDetail(String url) async {
    final response = await _client.get(Uri.parse(url), headers: defaultHeaders);
    if (response.statusCode != 200) return null;
    final json = jsonDecode(response.body);
    if (json is! Map) return null;
    final data = json['data'];
    if (data is! Map) return null;
    final title = BeenarTitle.fromJson(Map<String, dynamic>.from(data));
    if (title.id.isEmpty) return null;
    return title;
  }

  List<BeenarTitle> _titlesFromBucket(dynamic bucket) {
    if (bucket is List) return _titles(bucket);
    if (bucket is Map && bucket['data'] is List) return _titles(bucket['data'] as List);
    return const [];
  }

  List<BeenarTitle> _titles(List raw) {
    final items = <BeenarTitle>[];
    for (final row in raw) {
      if (row is! Map) continue;
      final title = BeenarTitle.fromJson(Map<String, dynamic>.from(row));
      if (title.id.isEmpty) continue;
      items.add(title);
    }
    return items;
  }

  List<BeenarNamedItem> _namedList(dynamic raw) {
    if (raw is! List) return const [];
    final items = <BeenarNamedItem>[];
    for (final row in raw) {
      if (row is! Map) continue;
      final item = BeenarNamedItem.fromJson(Map<String, dynamic>.from(row));
      if (item.name.trim().isEmpty) continue;
      items.add(item);
    }
    return items;
  }
}
