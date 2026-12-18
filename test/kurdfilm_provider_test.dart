
import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/providers/kurdfilm/kurdfilm_provider.dart';

void main() {
  test('fetchMovies returns data', () async {
    final provider = KurdFilmProvider();
    final movies = await provider.fetchMovies(1);
    expect(movies, isNotNull);
  });
}
