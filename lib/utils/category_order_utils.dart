enum CategoryOrderSection { liveTv, movies, tvShows }

extension CategoryOrderSectionKey on CategoryOrderSection {
  String get prefsKey {
    switch (this) {
      case CategoryOrderSection.liveTv:
        return 'category_order_live_tv';
      case CategoryOrderSection.movies:
        return 'category_order_movies';
      case CategoryOrderSection.tvShows:
        return 'category_order_tv_shows';
    }
  }
}

class CategoryOrderItem {
  final String id;
  final String label;

  const CategoryOrderItem({required this.id, required this.label});
}

/// Helper to determine if a category represents the user's favorites row.
bool isFavoritesCategory(String? category) {
  if (category == null) return false;
  final upper = category.trim().toUpperCase();
  return upper == 'FAVORITES' || upper == 'دڵخوازەکان';
}

/// Applies a saved order: known ids first, then any new ids in [defaultOrder].
/// If a favorites category exists in [defaultOrder], it is always pinned at index 0.
List<String> applySavedCategoryOrder(
  List<String> defaultOrder,
  List<String> savedOrder,
) {
  if (defaultOrder.isEmpty) return const [];

  final favIndex = defaultOrder.indexWhere((id) => isFavoritesCategory(id));
  final String? favId = favIndex != -1 ? defaultOrder[favIndex] : null;

  final nonFavDefault = defaultOrder.where((id) => !isFavoritesCategory(id)).toList();
  final nonFavSaved = savedOrder.where((id) => !isFavoritesCategory(id)).toList();

  final result = <String>[];
  if (nonFavSaved.isEmpty) {
    final seen = <String>{};
    for (final id in nonFavDefault) {
      if (seen.add(id)) result.add(id);
    }
  } else {
    final remaining = nonFavDefault.toSet();
    for (final id in nonFavSaved) {
      if (remaining.remove(id)) {
        result.add(id);
      }
    }
    for (final id in nonFavDefault) {
      if (remaining.contains(id)) {
        result.add(id);
      }
    }
  }

  if (favId != null) {
    result.insert(0, favId);
  }

  return result;
}

List<CategoryOrderItem> orderItems(
  List<CategoryOrderItem> items,
  List<String> savedOrder,
) {
  final orderedIds = applySavedCategoryOrder(
    items.map((e) => e.id).toList(),
    savedOrder,
  );
  final byId = {for (final item in items) item.id: item};
  return orderedIds.map((id) => byId[id]).whereType<CategoryOrderItem>().toList();
}
