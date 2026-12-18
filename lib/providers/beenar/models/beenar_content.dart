/// A Beenar movie or series. Playback URLs are intentionally not stored.
class BeenarTitle {
  final String id;
  final String name;
  final String? overview;
  final String? poster;
  final String? backdrop;
  final String? year;
  final bool isSeries;
  final List<String> genres;
  final String? country;
  final List<BeenarSeason> seasons;

  const BeenarTitle({
    required this.id,
    required this.name,
    this.overview,
    this.poster,
    this.backdrop,
    this.year,
    this.isSeries = false,
    this.genres = const [],
    this.country,
    this.seasons = const [],
  });

  BeenarTitle copyWith({bool? isSeries, List<BeenarSeason>? seasons}) {
    return BeenarTitle(
      id: id,
      name: name,
      overview: overview,
      poster: poster,
      backdrop: backdrop,
      year: year,
      isSeries: isSeries ?? this.isSeries,
      genres: genres,
      country: country,
      seasons: seasons ?? this.seasons,
    );
  }

  factory BeenarTitle.fromJson(Map<String, dynamic> json) {
    final release = (json['release_date'] ?? json['year'] ?? '').toString();
    final poster = _firstText(json['path_poster'], json['poster']);
    final backdrop = _firstText(json['path_backdrop'], json['backdrop']);
    final seasons = <BeenarSeason>[];
    final rawSeasons = json['seasons'];
    if (rawSeasons is List) {
      for (final raw in rawSeasons) {
        if (raw is Map) {
          seasons.add(BeenarSeason.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return BeenarTitle(
      id: json['id'].toString(),
      name: (json['name'] ?? json['title'] ?? 'Untitled').toString(),
      overview: _nullableText(json['description'] ?? json['overview']),
      poster: poster,
      backdrop: backdrop,
      year: release.length >= 4 ? release.substring(0, 4) : (release.isEmpty ? null : release),
      isSeries: json['is_series'] == 1 || json['is_series'] == true,
      genres: _genreNames(json['genres']),
      country: _countryName(json['country']),
      seasons: seasons,
    );
  }
}

class BeenarSeason {
  final String? id;
  final int number;
  final String? poster;
  final List<BeenarEpisode> episodes;

  const BeenarSeason({
    this.id,
    required this.number,
    this.poster,
    this.episodes = const [],
  });

  BeenarSeason copyWith({List<BeenarEpisode>? episodes}) {
    return BeenarSeason(
      id: id,
      number: number,
      poster: poster,
      episodes: episodes ?? this.episodes,
    );
  }

  factory BeenarSeason.fromJson(Map<String, dynamic> json) {
    final rawId = json['id']?.toString().trim() ?? '';
    final number = int.tryParse('${json['number'] ?? json['season_number'] ?? ''}') ?? 0;
    final episodes = <BeenarEpisode>[];
    final raw = json['episodes'];
    if (raw is List) {
      for (final item in raw) {
        if (item is Map) {
          episodes.add(BeenarEpisode.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    episodes.sort((a, b) => a.number.compareTo(b.number));
    return BeenarSeason(
      id: rawId.isEmpty ? null : rawId,
      number: number,
      poster: _firstText(json['path_poster'], json['poster']),
      episodes: episodes.where((episode) => episode.number > 0).toList(),
    );
  }
}

class BeenarEpisode {
  final int number;
  final String name;

  const BeenarEpisode({required this.number, required this.name});

  factory BeenarEpisode.fromJson(Map<String, dynamic> json) {
    final number = int.tryParse('${json['episode_number'] ?? json['number'] ?? ''}') ?? 0;
    final name = (json['name'] ?? json['title'] ?? '').toString().trim();
    return BeenarEpisode(
      number: number,
      name: name.isEmpty ? 'Episode $number' : name,
    );
  }
}

class BeenarNamedItem {
  final String id;
  final String name;

  const BeenarNamedItem({required this.id, required this.name});

  factory BeenarNamedItem.fromJson(Map<String, dynamic> json) {
    return BeenarNamedItem(
      id: json['id'].toString(),
      name: (json['name'] ?? '').toString(),
    );
  }
}

class BeenarPage {
  final List<BeenarTitle> items;
  final int currentPage;
  final int lastPage;
  final int total;

  const BeenarPage({
    required this.items,
    required this.currentPage,
    required this.lastPage,
    required this.total,
  });
}

String? beenarAssetUrl(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  if (value.startsWith('http://') || value.startsWith('https://')) return value;
  if (value.startsWith('//')) return 'https:$value';
  final path = value.startsWith('/') ? value : '/$value';
  return 'https://beenar.net$path';
}

String? _firstText(dynamic primary, dynamic fallback) {
  for (final raw in [primary, fallback]) {
    final text = raw?.toString().trim() ?? '';
    if (text.isNotEmpty && text != 'null') return text;
  }
  return null;
}

String? _nullableText(dynamic raw) {
  final text = raw?.toString().trim() ?? '';
  return text.isEmpty ? null : text;
}

String? _countryName(dynamic raw) {
  if (raw is Map) return _nullableText(raw['name']);
  return _nullableText(raw);
}

List<String> _genreNames(dynamic raw) {
  if (raw is! List) return const [];
  final names = <String>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final nested = item['genre'];
    final name = nested is Map ? nested['name'] : item['name'];
    final text = name?.toString().trim() ?? '';
    if (text.isNotEmpty) names.add(text);
  }
  return names;
}
