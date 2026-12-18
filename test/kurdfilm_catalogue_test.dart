import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/models/movie.dart';
import 'package:live_wave/providers/kurdfilm/kurdfilm_catalogue.dart';
import 'package:live_wave/providers/kurdfilm/models/kurdfilm_content.dart';
import 'package:live_wave/utils/genre_sections.dart';

void main() {
  test('keeps a KurdFilm title when no TMDB id is available', () {
    final movie = KurdFilmCatalogueMapper().placeholderMovie(
      KurdFilmContent(
        id: '99',
        title: 'Local Title',
        poster: 'https://image.tmdb.org/t/p/w500/x.jpg',
        rating: 7.5,
        year: '2024',
      ),
    );

    expect(movie.title, 'Local Title');
    expect(movie.isKurdFilm, isTrue);
    expect(movie.kurdFilmId, '99');
    expect(movie.id, -99);
    expect(movie.posterPath, contains('image.tmdb.org'));
    expect(movie.voteAverage, 7.5);
    expect(movie.year, '2024');
  });

  test('uses a TMDB id supplied by KurdFilm', () {
    final show = KurdFilmCatalogueMapper().placeholderShow(
      KurdFilmContent(id: '5', title: 'Show', tmdbId: 42, year: '2020'),
    );
    expect(show.id, 42);
    expect(show.kurdFilmId, '5');
    expect(show.isKurdFilm, isTrue);
  });

  test('groups movies into genre rows and keeps untitled genres', () {
    final action = KurdFilmCatalogueMapper().placeholderMovie(
      KurdFilmContent(id: '1', title: 'A', genres: const ['Action', 'Drama']),
    );
    final bare = KurdFilmCatalogueMapper().placeholderMovie(
      KurdFilmContent(id: '2', title: 'B'),
    );
    final sections = genreSections([action, bare], (Movie movie) => movie.genreLabels);
    expect(sections.map((s) => s.title), ['ACTION', 'DRAMA', 'OTHER']);
    expect(sections.first.items, hasLength(1));
    expect(sections.last.items.single.title, 'B');
  });

  test('keeps separate rows for genres outside latin letters', () {
    final drama = KurdFilmCatalogueMapper().placeholderMovie(
      KurdFilmContent(id: '1', title: 'A', genres: const ['دراما']),
    );
    final action = KurdFilmCatalogueMapper().placeholderMovie(
      KurdFilmContent(id: '2', title: 'B', genres: const ['ئاکشن']),
    );
    final sections = genreSections([drama, action], (Movie movie) => movie.genreLabels);
    expect(sections, hasLength(2));
    expect(sections.map((section) => section.id).toSet(), hasLength(2));
    expect(sections.map((section) => section.items.single.title).toSet(), {'A', 'B'});
  });
}
