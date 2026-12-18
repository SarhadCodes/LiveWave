class GenreSection<T> {
  final String id;
  final String title;
  final List<T> items;

  const GenreSection({
    required this.id,
    required this.title,
    required this.items,
  });
}

/// Groups a catalogue by genre. A title with several genres appears in each
/// of those rows. Titles with no genre stay in Other so they are not dropped.
List<GenreSection<T>> genreSections<T>(
  List<T> items,
  List<String> Function(T item) labelsOf,
) {
  final buckets = <String, List<T>>{};
  final displayNames = <String, String>{};
  for (final item in items) {
    final labels = labelsOf(item).map((label) => label.trim()).where((label) => label.isNotEmpty).toList();
    final names = labels.isEmpty ? const ['Other'] : labels;
    final seenOnItem = <String>{};
    for (final name in names) {
      final key = name.toLowerCase();
      if (!seenOnItem.add(key)) continue;
      displayNames.putIfAbsent(key, () => name);
      buckets.putIfAbsent(key, () => []).add(item);
    }
  }

  final keys = buckets.keys.toList()
    ..sort((a, b) {
      if (a == 'other') return 1;
      if (b == 'other') return -1;
      final byCount = buckets[b]!.length.compareTo(buckets[a]!.length);
      if (byCount != 0) return byCount;
      return a.compareTo(b);
    });

  return [
    for (final key in keys)
      GenreSection(
        id: 'genre:$key',
        title: displayNames[key]!.toUpperCase(),
        items: buckets[key]!,
      ),
  ];
}
