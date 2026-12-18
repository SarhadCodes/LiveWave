class TvShow {
  final int id;
  final String name;
  final String overview;
  final String posterPath;
  final String backdropPath;
  final String firstAirDate;
  final double voteAverage;
  final int voteCount;
  final List<int> genreIds;
  final List<String> genreLabels;
  final double popularity;
  /// Typical episode runtime in minutes when TMDB provides one.
  final int runtimeMinutes;
  /// Xtream series id when loaded from IPTV catalog.
  final int? xtreamSeriesId;
  /// Xtream / M3U category name.
  final String? categoryName;
  /// KurdFilm catalog id when sourced from KurdFilm.
  final String? kurdFilmId;
  /// Beenar catalog id when sourced from Beenar.
  final String? beenarId;
  /// Origin country when the catalogue provides one.
  final String? country;

  TvShow({
    required this.id,
    required this.name,
    required this.overview,
    required this.posterPath,
    required this.backdropPath,
    required this.firstAirDate,
    required this.voteAverage,
    required this.voteCount,
    required this.genreIds,
    this.genreLabels = const [],
    required this.popularity,
    this.runtimeMinutes = 0,
    this.xtreamSeriesId,
    this.categoryName,
    this.kurdFilmId,
    this.beenarId,
    this.country,
  });

  bool get isXtream => xtreamSeriesId != null;
  bool get isKurdFilm =>
      categoryName == 'KurdFilm' || (kurdFilmId != null && kurdFilmId!.isNotEmpty);
  bool get isBeenar =>
      categoryName == 'Beenar' || (beenarId != null && beenarId!.isNotEmpty);

  factory TvShow.fromXtream({
    required int seriesId,
    required String name,
    required String overview,
    required String posterPath,
    required String backdropPath,
    required String firstAirDate,
    required double rating,
    required String categoryName,
    required int order,
  }) {
    return TvShow(
      id: -seriesId,
      name: name,
      overview: overview.isNotEmpty ? overview : categoryName,
      posterPath: posterPath,
      backdropPath: backdropPath,
      firstAirDate: firstAirDate,
      voteAverage: rating,
      voteCount: 0,
      genreIds: const [],
      popularity: (1000 - order).toDouble(),
      xtreamSeriesId: seriesId,
      categoryName: categoryName,
    );
  }

  factory TvShow.fromJson(Map<String, dynamic> json) {
    return TvShow(
      id: json['id'] ?? 0,
      name: json['name'] ?? '',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? '',
      firstAirDate: json['first_air_date'] ?? '',
      voteAverage: (json['vote_average'] ?? 0).toDouble(),
      voteCount: json['vote_count'] ?? 0,
      genreIds: List<int>.from(json['genre_ids'] ?? []),
      popularity: (json['popularity'] ?? 0).toDouble(),
    );
  }

  factory TvShow.fromKurdFilm(Map<String, dynamic> json) {
    final release = (json['release_date'] ?? json['year'] ?? '').toString();
    return TvShow(
      id: json['tmdbId'] ?? (json['id'] is int ? -json['id'] : -1),
      name: json['title'] ?? 'Untitled',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? json['poster_path'] ?? '',
      firstAirDate: release.length == 4 ? '$release-01-01' : release,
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

  factory TvShow.fromBeenar(Map<String, dynamic> json) {
    final release = (json['release_date'] ?? json['year'] ?? '').toString();
    return TvShow(
      id: json['tmdbId'] ?? (json['id'] is int ? -json['id'] : -1),
      name: json['title'] ?? 'Untitled',
      overview: json['overview'] ?? '',
      posterPath: json['poster_path'] ?? '',
      backdropPath: json['backdrop_path'] ?? json['poster_path'] ?? '',
      firstAirDate: release.length == 4 ? '$release-01-01' : release,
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

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'overview': overview,
      'poster_path': posterPath,
      'backdrop_path': backdropPath,
      'first_air_date': firstAirDate,
      'vote_average': voteAverage,
      'vote_count': voteCount,
      'genre_ids': genreIds,
      'popularity': popularity,
    };
  }

  String get year {
    if (firstAirDate.length >= 4) {
      return firstAirDate.substring(0, 4);
    }
    return '';
  }

  String get ratingFormatted => voteAverage.toStringAsFixed(1);

  static const Map<int, String> genreMap = {
    10759: 'Action & Adventure',
    16: 'Animation',
    35: 'Comedy',
    80: 'Crime',
    99: 'Documentary',
    18: 'Drama',
    10751: 'Family',
    10762: 'Kids',
    9648: 'Mystery',
    10763: 'News',
    10764: 'Reality',
    10765: 'Sci-Fi & Fantasy',
    10766: 'Soap',
    10767: 'Talk',
    10768: 'War & Politics',
    37: 'Western',
  };

  List<String> get genreNames {
    return genreIds
        .map((id) => genreMap[id])
        .where((name) => name != null)
        .cast<String>()
        .toList();
  }
}
