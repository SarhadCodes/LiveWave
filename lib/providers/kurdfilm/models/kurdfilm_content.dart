class KurdFilmContent {
  final String id;
  final String title;
  final String? poster;
  final String? cover;
  final String? year;
  final int? tmdbId;
  final String? slug;
  final String? kind;
  final double rating;
  final List<String> genres;

  KurdFilmContent({
    required this.id,
    required this.title,
    this.poster,
    this.cover,
    this.year,
    this.tmdbId,
    this.slug,
    this.kind,
    this.rating = 0,
    this.genres = const [],
  });

  factory KurdFilmContent.fromJson(Map<String, dynamic> json) {
    final rawTmdb = json['tmdb_id'] ?? json['tmdbId'];
    int? tmdbId;
    if (rawTmdb is int) {
      tmdbId = rawTmdb;
    } else if (rawTmdb != null) {
      tmdbId = int.tryParse(rawTmdb.toString());
    }

    final poster = (json['image'] ?? json['poster'] ?? json['poster_path'])
        ?.toString();
    final cover = (json['cover'] ?? json['backdrop_path'])?.toString();
    final year = (json['releasedate'] ?? json['year'] ?? json['release_date'])
        ?.toString();

    final rawGenres = json['genre'];
    final genres = rawGenres is List
        ? rawGenres.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    final rawRating = json['rating'];
    final rating = rawRating is num ? rawRating.toDouble() : double.tryParse('$rawRating') ?? 0;

    return KurdFilmContent(
      id: json['id'].toString(),
      title: (json['title'] ?? 'Unknown').toString(),
      poster: poster,
      cover: cover,
      year: year != null && year.length >= 4 ? year.substring(0, 4) : year,
      tmdbId: tmdbId,
      slug: json['slug']?.toString(),
      kind: json['kind']?.toString(),
      rating: rating,
      genres: genres,
    );
  }
}
