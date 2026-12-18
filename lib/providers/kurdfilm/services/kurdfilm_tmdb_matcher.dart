
import 'package:live_wave/metadata/services/tmdb_metadata_service.dart';
import 'package:live_wave/providers/kurdfilm/models/kurdfilm_content.dart';

class KurdFilmTMDBMatcher {
  final TmdbMetadataService _tmdbService = TmdbMetadataService();

  Future<int?> matchContent(KurdFilmContent content, bool isMovie) async {
    // Prefer the TMDB id already returned by the KurdFilm API.
    if (content.tmdbId != null && content.tmdbId! > 0) {
      return content.tmdbId;
    }

    final query = content.title;
    final year = content.year;
    
    // 1. Search TMDB
    final results = isMovie 
        ? await _tmdbService.searchMovies(query) 
        : await _tmdbService.searchTvShows(query);
    
    if (results.isEmpty) return null;

    // Exact title, and year when KurdFilm has one. More than one hit is
    // not a reliable match, so the title stays on KurdFilm artwork.
    final exact = <int>[];
    for (final result in results) {
      final String? resultTitle =
          isMovie ? (result as dynamic).title : (result as dynamic).name;
      final String? resultDate = isMovie
          ? (result as dynamic).releaseDate as String?
          : (result as dynamic).firstAirDate as String?;
      final resultYear =
          resultDate != null && resultDate.length >= 4 ? resultDate.substring(0, 4) : null;
      if (resultTitle?.toLowerCase() != query.toLowerCase()) continue;
      if (year != null && resultYear != year) continue;
      final id = (result as dynamic).id as int?;
      if (id != null && id > 0) exact.add(id);
    }
    if (exact.length == 1) return exact.first;
    return null;
  }
}
