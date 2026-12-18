class Movie {
  final int id;
  final String title;
  final String overview;
  final String posterPath;
  final String backdropPath;
  final String releaseDate;
  final double voteAverage;
  final int voteCount;
  final List<int> genreIds;
  final List<String> genreLabels;
  final double popularity;
  /// Runtime in minutes when TMDB provides one.
  final int runtimeMinutes;
  /// Direct play URL when loaded from Xtream Codes VOD or Telegram ingest.
  final String? streamUrl;
  /// Xtream / M3U category name.
  final String? categoryName;
  /// KurdFilm catalog id when sourced from KurdFilm.
  final String? kurdFilmId;
  /// Beenar catalog id when sourced from Beenar.
  final String? beenarId;
  /// Origin country when the catalogue provides one.
  final String? country;

  Movie({
    required this.id,
    required this.title,
    required this.overview,
    required this.posterPath,
    required this.backdropPath,
    required this.releaseDate,
    required this.voteAverage,
    required this.voteCount,
    required this.genreIds,
    this.genreLabels = const [],
    required this.popularity,
    this.runtimeMinutes = 0,
    this.streamUrl,
    this.categoryName,
    this.kurdFilmId,
    this.beenarId,
    this.country,
  });

  bool get isXtream => streamUrl != null && streamUrl!.isNotEmpty;
  bool get isKurdFilm =>
      categoryName == 'KurdFilm' || (kurdFilmId != null && kurdFilmId!.isNotEmpty);
  bool get isBeenar =>
      categoryName == 'Beenar' || (beenarId != null && beenarId!.isNotEmpty);

  factory Movie.fromXtream({
    required int streamId,
    required String title,
    required String overview,
    required String posterPath,
    required String backdropPath,
    required String releaseDate,
    required double rating,
    required String streamUrl,
    required String categoryName,
    required int order,
  }) {
    return Movie(
      id: -streamId,
      title: title,
      overview: overview.isNotEmpty ? overview : categoryName,
      posterPath: posterPath,
      backdropPath: backdropPath,
      releaseDate: releaseDate,
      voteAverage: rating,
      voteCount: 0,
      genreIds: const [],
      popularity: (1000 - order).toDouble(),
      streamUrl: streamUrl,
      categoryName: categoryName,
    );
  }

  factory Movie.fromTelegram(Map<String, dynamic> json) {
    final genres = (json['genres'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    final mappedIds = genres.map(genreIdForName).whereType<int>().toList();
    final poster = (json['posterUrl'] ?? '').toString();
    final year = json['year'];
    return Movie(
      id: json['id'] ?? 0,
      title: (json['title'] ?? json['originalTitle'] ?? 'Untitled').toString(),
      overview: (json['description'] ?? '').toString(),
      posterPath: poster,
      backdropPath: poster,
      releaseDate: year != null ? '$year-01-01' : '',
      voteAverage: (json['rating'] is num) ? (json['rating'] as num).toDouble() : 0,
      voteCount: 0,
      genreIds: mappedIds,
      popularity: 950,
      streamUrl: (json['playUrl'] ?? '').toString(),
      categoryName: 'WAVE',
    );
  }

  factory Movie.fromKurdFilm(Map<String, dynamic> json) {
    final release = (json['release_date'] ?? json['year'] ?? '').toString();
    return Movie(
      id: json['tmdbId'] ?? (json['id'] is int ? -json['id'] : -1),
      title: json['title'] ?? 'Untitled',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? json['poster_path'] ?? '',
      releaseDate: release.length == 4 ? '$release-01-01' : release,
      voteAverage: (json['vote_average'] ?? 0).toDouble(),
      voteCount: json['vote_count'] ?? 0,
      genreIds: List<int>.from(json['genre_ids'] ?? []),
      genreLabels: (json['genre_names'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const [],
      popularity: (json['popularity'] ?? 0).toDouble(),
      runtimeMinutes: (json['runtime'] as num?)?.toInt() ?? 0,
      categoryName: 'KurdFilm',
      kurdFilmId: json['kurdFilmId']?.toString(),
    );
  }

  factory Movie.fromBeenar(Map<String, dynamic> json) {
    final release = (json['release_date'] ?? json['year'] ?? '').toString();
    return Movie(
      id: json['tmdbId'] ?? (json['id'] is int ? -json['id'] : -1),
      title: json['title'] ?? 'Untitled',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? json['poster_path'] ?? '',
      releaseDate: release.length == 4 ? '$release-01-01' : release,
      voteAverage: (json['vote_average'] ?? 0).toDouble(),
      voteCount: json['vote_count'] ?? 0,
      genreIds: List<int>.from(json['genre_ids'] ?? []),
      genreLabels: (json['genre_names'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const [],
      popularity: (json['popularity'] ?? 0).toDouble(),
      runtimeMinutes: (json['runtime'] as num?)?.toInt() ?? 0,
      categoryName: 'Beenar',
      beenarId: json['beenarId']?.toString(),
      country: json['country']?.toString(),
    );
  }

  factory Movie.fromJson(Map<String, dynamic> json) {
    return Movie(
      id: json['id'] ?? 0,
      title: json['title'] ?? '',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? '',
      releaseDate: json['release_date'] ?? '',
      voteAverage: (json['vote_average'] ?? 0).toDouble(),
      voteCount: json['vote_count'] ?? 0,
      genreIds: List<int>.from(json['genre_ids'] ?? []),
      popularity: (json['popularity'] ?? 0).toDouble(),
    );
  }


  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'overview': overview,
      'poster_path': posterPath,
      'backdrop_path': backdropPath,
      'release_date': releaseDate,
      'vote_average': voteAverage,
      'vote_count': voteCount,
      'genre_ids': genreIds,
      'popularity': popularity,
    };
  }

  String get year {
    if (releaseDate.length >= 4) {
      return releaseDate.substring(0, 4);
    }
    return '';
  }

  String get ratingFormatted => voteAverage.toStringAsFixed(1);

  static const Map<int, String> genreMap = {
    28: 'Action',
    12: 'Adventure',
    16: 'Animation',
    35: 'Comedy',
    80: 'Crime',
    99: 'Documentary',
    18: 'Drama',
    10751: 'Family',
    14: 'Fantasy',
    36: 'History',
    27: 'Horror',
    10402: 'Music',
    9648: 'Mystery',
    10749: 'Romance',
    878: 'Science Fiction',
    10770: 'TV Movie',
    53: 'Thriller',
    10752: 'War',
    37: 'Western',
  };

  List<String> get genreNames {
    return genreIds
        .map((id) => genreMap[id])
        .where((name) => name != null)
        .cast<String>()
        .toList();
  }

  static int? genreIdForName(String name) {
    for (final entry in genreMap.entries) {
      if (entry.value.toLowerCase() == name.toLowerCase()) return entry.key;
    }
    return null;
  }
}
