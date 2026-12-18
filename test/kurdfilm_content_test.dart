import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/providers/kurdfilm/models/kurdfilm_content.dart';
import 'package:live_wave/models/movie.dart';
import 'package:live_wave/models/tv_show.dart';

void main() {
  test('KurdFilmContent.fromJson reads API list shape', () {
    final content = KurdFilmContent.fromJson({
      'id': 21465827194,
      'kind': 'movie',
      'tmdb_id': 573791,
      'title': 'The Battle: Roar to Victory',
      'slug': 'the-battle-roar-to-victory',
      'image': 'https://app.kurdfilm.krd/assets/media/images/x.jpg',
      'cover': 'https://image.tmdb.org/t/p/original/y.jpg',
      'releasedate': '2019',
    });

    expect(content.id, '21465827194');
    expect(content.tmdbId, 573791);
    expect(content.poster, contains('images/x.jpg'));
    expect(content.cover, contains('y.jpg'));
    expect(content.year, '2019');
  });

  test('Movie.fromKurdFilm stores kurdFilmId and isKurdFilm', () {
    final movie = Movie.fromKurdFilm({
      'tmdbId': 573791,
      'kurdFilmId': '21465827194',
      'title': 'Battle',
      'poster_path': '/p.jpg',
      'release_date': '2019',
    });
    expect(movie.isKurdFilm, isTrue);
    expect(movie.kurdFilmId, '21465827194');
    expect(movie.id, 573791);
    expect(movie.isXtream, isFalse);
  });

  test('TvShow.fromKurdFilm stores kurdFilmId and isKurdFilm', () {
    final show = TvShow.fromKurdFilm({
      'tmdbId': 279246,
      'kurdFilmId': '2146540014',
      'title': 'Empress',
      'poster_path': '/p.jpg',
      'release_date': '2026',
    });
    expect(show.isKurdFilm, isTrue);
    expect(show.kurdFilmId, '2146540014');
    expect(show.isXtream, isFalse);
  });
}
