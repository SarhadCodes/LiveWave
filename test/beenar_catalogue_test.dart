import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:live_wave/providers/beenar/beenar_catalogue.dart';
import 'package:live_wave/providers/beenar/beenar_provider.dart';
import 'package:live_wave/providers/beenar/models/beenar_content.dart';
import 'package:live_wave/providers/beenar/services/beenar_tmdb_cache.dart';
import 'package:live_wave/providers/beenar/services/beenar_tmdb_matcher.dart';
import 'package:live_wave/services/tmdb_service.dart';

void main() {
  test('uses the English catalogue name', () {
    final title = BeenarTitle.fromJson({
      'id': 2715,
      'name': 'Suits',
      'name_en': 'سوتس',
      'is_series': 1,
      'genres': [
        {
          'genre': {'name': 'دراما'},
        },
      ],
    });
    expect(title.name, 'Suits');
    expect(title.genres, ['دراما']);
    expect(title.isSeries, isTrue);
  });

  test('keeps a Beenar movie when TMDB has not matched it', () {
    final movie = BeenarCatalogueMapper().placeholderMovie(
      const BeenarTitle(
        id: '3068',
        name: 'The Odyssey',
        poster: '/storage/media-images/poster/odyssey.jpg',
        year: '2026',
        genres: ['ئاکشن'],
        country: 'United States',
      ),
    );

    expect(movie.isBeenar, isTrue);
    expect(movie.isKurdFilm, isFalse);
    expect(movie.beenarId, '3068');
    expect(movie.kurdFilmId, isNull);
    expect(movie.id, -3068);
    expect(movie.title, 'The Odyssey');
    expect(movie.posterPath, 'https://beenar.net/storage/media-images/poster/odyssey.jpg');
    expect(movie.genreLabels, ['ئاکشن']);
    expect(movie.country, 'United States');
    expect(movie.year, '2026');
  });

  test('matches one exact English title and year', () {
    final id = beenarSingleMatch(
      title: 'Suits',
      year: '2011',
      results: const [
        BeenarTmdbCandidate(id: 1, title: 'Suits', year: '2018'),
        BeenarTmdbCandidate(id: 2, title: 'Suits', year: '2011'),
        BeenarTmdbCandidate(id: 3, title: 'Suit', year: '2011'),
      ],
    );
    expect(id, 2);
  });

  test('matches when only the dash character differs', () {
    final id = beenarSingleMatch(
      title: 'Drive - The Pretenders',
      year: '2026',
      results: const [
        BeenarTmdbCandidate(id: 8, title: 'Drive – The Pretenders', year: '2026'),
        BeenarTmdbCandidate(id: 9, title: 'Drive', year: '2011'),
      ],
    );
    expect(id, 8);
  });

  test('accepts the original title when it is the only exact hit', () {
    final id = beenarSingleMatch(
      title: 'Suits',
      year: '2011',
      results: const [
        BeenarTmdbCandidate(id: 2, title: 'Suits (2011)', originalTitle: 'Suits', year: '2011'),
        BeenarTmdbCandidate(id: 9, title: 'Suits', originalTitle: 'Suits', year: '2018'),
      ],
    );
    expect(id, 2);
  });

  test('rejects an ambiguous TMDB title match', () {
    final id = beenarSingleMatch(
      title: 'Suits',
      year: '2011',
      results: const [
        BeenarTmdbCandidate(id: 2, title: 'Suits', year: '2011'),
        BeenarTmdbCandidate(id: 4, title: 'Suits', year: '2011'),
      ],
    );
    expect(id, isNull);
  });

  test('pages the movie catalogue and stops on the last page', () async {
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add('${request.method} ${request.url.path} ${request.body}');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final page = body['page'] as int;
      expect(body['part'], 1);
      return http.Response(
        jsonEncode({
          'data': {
            'current_page': page,
            'last_page': 2,
            'total': 2,
            'data': [
              {
                'id': page,
                'name': 'Movie $page',
                'is_series': 0,
                'release_date': '2024-01-01',
                'genres': [
                  {'genre': {'name': 'Drama'}},
                ],
              },
            ],
          },
        }),
        200,
      );
    });

    final titles = await BeenarProvider(client: client).fetchAllMovies(maxPages: 12);
    expect(titles.map((item) => item.id), ['1', '2']);
    expect(requested, hasLength(2));
    expect(titles.first.genres, ['Drama']);
  });

  test('loads seasons and episodes without subtitle tracks', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/client/series-show/2715');
      expect(request.url.queryParameters['part'], '2');
      return http.Response(
        jsonEncode({
          'data': {
            'id': 2715,
            'name': 'Suits',
            'name_en': 'local-name',
            'is_series': 1,
            'release_date': '2011-07-23',
            'english_subtitle': 0,
            'country': {'name': 'United States'},
            'seasons': [
              {
                'id': 754,
                'number': '1',
                'episodes_count': 1,
                'episodes': [
                  {
                    'id': 6087,
                    'episode_number': '1',
                    'name': 'Pilot',
                    'videos': [
                      {'url': 'https://example.invalid/embed', 'category': 'full'},
                    ],
                  },
                ],
              },
            ],
          },
        }),
        200,
      );
    });

    final show = await BeenarProvider(client: client).fetchTvShowDetail('2715');
    expect(show?.name, 'Suits');
    expect(show?.country, 'United States');
    expect(show?.seasons, hasLength(1));
    expect(show?.seasons.first.episodes.single.name, 'Pilot');
    expect(show?.seasons.first.episodes.single.number, 1);
  });

  test('loads later seasons from series-season when the show omits their episodes', () async {
    final requested = <String>[];
    final client = MockClient((request) async {
      requested.add(request.url.path);
      if (request.url.path == '/api/client/series-season/667') {
        return http.Response(
          jsonEncode({
            'episodes': [
              {'episode_number': '1', 'name': 'A Son for a Son'},
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'data': {
            'id': 1638,
            'name': 'House of the Dragon',
            'is_series': 1,
            'seasons': [
              {
                'id': 497,
                'number': 1,
                'episodes_count': 1,
                'episodes': [
                  {'episode_number': '1', 'name': 'The Heirs of the Dragon'},
                ],
              },
              {
                'id': 667,
                'number': 2,
                'episodes_count': 1,
              },
            ],
          },
        }),
        200,
      );
    });

    final show = await BeenarProvider(client: client).fetchTvShowDetail('1638');
    expect(show?.seasons.map((season) => season.number), [1, 2]);
    expect(show?.seasons[1].episodes.single.name, 'A Son for a Son');
    expect(requested, contains('/api/client/series-season/667'));
  });

  test('search keeps movies and series in separate lists', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/client/search');
      expect(jsonDecode(request.body)['q'], 'suits');
      return http.Response(
        jsonEncode({
          'data': {
            'movie': {
              'data': [
                {'id': 9, 'name': 'Suit Movie', 'is_series': 0},
              ],
            },
            'series': {
              'data': [
                {'id': 2715, 'name': 'Suits', 'is_series': 1},
              ],
            },
          },
        }),
        200,
      );
    });

    final result = await BeenarProvider(client: client).search('suits');
    expect(result.movies.single.name, 'Suit Movie');
    expect(result.movies.single.isSeries, isFalse);
    expect(result.shows.single.name, 'Suits');
    expect(result.shows.single.isSeries, isTrue);
    final mapped = BeenarCatalogueMapper().placeholderShow(result.shows.single);
    expect(mapped.isBeenar, isTrue);
    expect(mapped.isKurdFilm, isFalse);
    expect(mapped.beenarId, '2715');
  });

  test('reads genres and countries from the filter endpoint', () async {
    final client = MockClient((request) async {
      expect(request.url.path, '/api/client/filter-title');
      return http.Response(
        jsonEncode({
          'genres': [
            {'id': 1, 'name': 'Drama'},
          ],
          'countries': [
            {'id': 4, 'name': 'United States'},
          ],
        }),
        200,
      );
    });

    final filters = await BeenarProvider(client: client).fetchFilters();
    expect(filters.genres.single.name, 'Drama');
    expect(filters.countries.single.name, 'United States');
  });

  test('stores full TMDB metadata and reuses the cached match', () async {
    var detailCalls = 0;
    final tmdb = _FakeTmdb(() => detailCalls++);
    final mapper = BeenarCatalogueMapper(
      tmdb: tmdb,
      cache: BeenarTmdbCache(persistent: false),
    );
    const title = BeenarTitle(id: '3066', name: 'Heart of the Beast', year: '2026');
    final first = await mapper.enrichMovie(title);
    final second = await mapper.enrichMovie(title);
    expect(detailCalls, 1);
    expect(first.id, 77);
    expect(first.beenarId, '3066');
    expect(first.overview, 'A full overview.');
    expect(first.voteAverage, 7.7);
    expect(first.voteCount, 1200);
    expect(first.runtimeMinutes, 104);
    expect(first.genreLabels, ['Action']);
    expect(first.posterPath, contains('image.tmdb.org'));
    expect(second.runtimeMinutes, 104);
  });
}

class _FakeTmdb extends TmdbService {
  _FakeTmdb(this.onDetails);
  final void Function() onDetails;

  @override
  Future<List<TmdbSearchHit>> searchMovieHits(String query) async {
    return const [
      TmdbSearchHit(id: 77, title: 'Heart of the Beast', originalTitle: 'Heart of the Beast', year: '2026'),
    ];
  }

  @override
  Future<Map<String, dynamic>> getMovieDetails(int movieId) async {
    onDetails();
    return {
      'title': 'Heart of the Beast',
      'original_title': 'Heart of the Beast',
      'overview': 'A full overview.',
      'poster_path': '/poster.jpg',
      'backdrop_path': '/back.jpg',
      'release_date': '2026-05-01',
      'vote_average': 7.7,
      'vote_count': 1200,
      'popularity': 40,
      'runtime': 104,
      'genres': [
        {'id': 28, 'name': 'Action'},
      ],
    };
  }
}

extension on BeenarTitle {
  String? get beenarSafeName => null;
}
