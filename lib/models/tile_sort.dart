import '../models/tile.dart';

/// Sort modes for the home screen tile library.
enum TileSort {
  recent,
  nameAsc,
  category,
  animatedFirst;

  String get label {
    switch (this) {
      case TileSort.recent:
        return 'Recently added';
      case TileSort.nameAsc:
        return 'Name (A–Z)';
      case TileSort.category:
        return 'Category';
      case TileSort.animatedFirst:
        return 'Animated first';
    }
  }

  static TileSort fromName(String? name) {
    if (name == 'liveFirst') return TileSort.animatedFirst;
    for (final s in values) {
      if (s.name == name) return s;
    }
    return TileSort.recent;
  }
}

/// Returns the sorted category IDs present in [tiles].
///
/// Always includes `'animated'` whenever any tile is animated (including custom
/// imported animated GIFs whose category is `'custom'`), and places `'animated'`
/// and `'custom'` near the front for quick access.
List<String> availableTileCategories(List<Tile> tiles) {
  final cats = <String>{};
  var hasAnimated = false;
  for (final t in tiles) {
    final c = t.category;
    if (c != null && c.isNotEmpty) cats.add(c);
    if (t.isAnimated) hasAnimated = true;
  }
  if (hasAnimated) cats.add('animated');

  int priority(String c) {
    if (c == 'animated') return 0;
    if (c == 'custom') return 1;
    return 2;
  }

  final list = cats.toList()
    ..sort((a, b) {
      final pa = priority(a);
      final pb = priority(b);
      if (pa != pb) return pa.compareTo(pb);
      return a.compareTo(b);
    });
  return list;
}

/// Pure filter + sort pipeline for the home screen tile grid.
List<Tile> filterAndSortTiles({
  required List<Tile> tiles,
  required String filter,
  required String query,
  required TileSort sort,
  required bool Function(String id) isFavorite,
}) {
  Iterable<Tile> result = tiles;

  switch (filter) {
    case 'all':
      break;
    case 'favorites':
      result = result.where((t) => isFavorite(t.id));
    case 'animated':
      result = result.where((t) => t.category == 'animated' || t.isAnimated);
    default:
      result = result.where((t) => t.category == filter);
  }

  final q = query.trim().toLowerCase();
  if (q.isNotEmpty) {
    result = result.where((t) => t.name.toLowerCase().contains(q));
  }

  final list = result.toList();
  switch (sort) {
    case TileSort.recent:
      list.sort((a, b) {
        final aTime = a.downloadedAt;
        final bTime = b.downloadedAt;
        if (aTime != null && bTime != null) {
          final cmp = bTime.compareTo(aTime);
          if (cmp != 0) return cmp;
        } else if (aTime != null) {
          return -1;
        } else if (bTime != null) {
          return 1;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    case TileSort.nameAsc:
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    case TileSort.category:
      list.sort((a, b) {
        final aCat = a.category?.trim() ?? '';
        final bCat = b.category?.trim() ?? '';
        final aEmpty = aCat.isEmpty;
        final bEmpty = bCat.isEmpty;
        if (aEmpty != bEmpty) return aEmpty ? 1 : -1;
        if (!aEmpty) {
          final c = aCat.toLowerCase().compareTo(bCat.toLowerCase());
          if (c != 0) return c;
        }
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    case TileSort.animatedFirst:
      list.sort((a, b) {
        if (a.isAnimated != b.isAnimated) return a.isAnimated ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
  }
  return list;
}
