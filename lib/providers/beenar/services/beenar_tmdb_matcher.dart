import '../../../services/tmdb_service.dart';
import '../models/beenar_content.dart';

class BeenarTmdbCandidate {
  final int id;
  final String title;
  final String originalTitle;
  final String? year;

  const BeenarTmdbCandidate({
    required this.id,
    required this.title,
    this.originalTitle = '',
    this.year,
  });
}

/// Compares catalogue titles without treating hyphen, en dash, and spacing as different names.
String beenarTitleKey(String value) {
  var text = value.toLowerCase().trim();
  text = text.replaceAll(RegExp(r'[\u2010\u2011\u2012\u2013\u2014\u2015\u2212]'), '-');
  text = text.replaceAll(RegExp(r'\s+'), ' ');
  text = text.replaceAll(RegExp(r'\s*-\s*'), '-');
  return text;
}

/// One exact English title or original title, and the release year when Beenar has one.
/// More than one distinct hit is not a reliable match.
int? beenarSingleMatch({
  required String title,
  required String? year,
  required List<BeenarTmdbCandidate> results,
}) {
  final query = beenarTitleKey(title);
  if (query.isEmpty) return null;
  final exact = <int>{};
  for (final result in results) {
    if (result.id <= 0) continue;
    final names = [result.title, result.originalTitle]
        .map(beenarTitleKey)
        .where((value) => value.isNotEmpty);
    if (!names.contains(query)) continue;
    if (year != null && year.isNotEmpty && result.year != year) continue;
    exact.add(result.id);
  }
  if (exact.length == 1) return exact.first;
  return null;
}

class BeenarTmdbMatcher {
  BeenarTmdbMatcher({TmdbService? tmdb}) : _tmdb = tmdb ?? TmdbService();

  final TmdbService _tmdb;

  Future<int?> matchTitle(BeenarTitle title, bool isMovie) async {
    final results = isMovie
        ? await _tmdb.searchMovieHits(title.name)
        : await _tmdb.searchTvHits(title.name);
    return beenarSingleMatch(
      title: title.name,
      year: title.year,
      results: [
        for (final result in results)
          BeenarTmdbCandidate(
            id: result.id,
            title: result.title,
            originalTitle: result.originalTitle,
            year: result.year,
          ),
      ],
    );
  }
}
