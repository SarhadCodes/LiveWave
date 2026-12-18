
import 'package:flutter_test/flutter_test.dart';
import 'package:live_wave/providers/kurdfilm/services/kurdfilm_tmdb_matcher.dart';
import 'package:live_wave/providers/kurdfilm/models/kurdfilm_content.dart';

void main() {
  test('Matcher performs basic search', () async {
    final matcher = KurdFilmTMDBMatcher();
    final content = KurdFilmContent(id: '1', title: 'Inception', year: '2010');
    final tmdbId = await matcher.matchContent(content, true);
    // Depending on network/api, this might return null or ID
    expect(tmdbId, isNotNull);
  });
}
