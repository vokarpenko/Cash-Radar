import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/transactions/transactions_repository.dart';

final categoryColorsProvider = Provider.autoDispose<CategoryColors>(
  (ref) => CategoryColors(
    ref.watch(transactionCategoriesProvider).value ?? const [],
  ),
  dependencies: [transactionCategoriesProvider],
);

/// The catalog is displayed alphabetically, but a new category always takes
/// the next creation slot. Renaming and reordering therefore preserve colors.
class CategoryColors {
  CategoryColors(List<TransactionCategory> categories) {
    final ordered = categories.toList();
    if (ordered.every((item) => item.createdAt != null)) {
      ordered.sort((a, b) {
        final order = a.createdAt!.compareTo(b.createdAt!);
        return order != 0 ? order : a.id.compareTo(b.id);
      });
    }
    for (final (index, item) in ordered.indexed) {
      final color = _at(index);
      _ids[item.id] = color;
      _names[(item.kind, _key(item.name))] = color;
    }
    next = _at(ordered.length);
  }

  final _ids = <String, Color>{};
  final _names = <(String, String), Color>{};
  late final Color next;

  static String _key(String name) => name.trim().toLowerCase();

  Color accent(String name, String kind, {String? id}) {
    final key = _key(name);
    final color = _ids[id] ?? _names[(kind, key)];
    if (color != null) return color;
    // Statement rows may refer to a category outside the loaded catalog.
    var hash = 5381;
    for (final unit in '$kind:$key'.codeUnits) {
      hash = (33 * hash + unit) & 0xffffff;
    }
    return _color(hash);
  }

  // Only generated swatches are cached. No names, IDs or other user data.
  static final _palette = <Color>[];
  static final _used = <int>{};

  static Color _at(int index) {
    while (_palette.length <= index) {
      // Pick the candidate farthest from its nearest existing neighbor.
      // Cap the search cost for unusually large catalogs.
      final start = _palette.length * 32;
      Color? best;
      var bestDistance = -1.0;
      for (var i = start; i < start + 32 || best == null; i++) {
        final candidate = _color(i);
        if (_used.contains(candidate.toARGB32())) continue;
        var nearest = double.infinity;
        for (final other in _palette.take(128)) {
          final r = candidate.r - other.r;
          final g = candidate.g - other.g;
          final b = candidate.b - other.b;
          final distance = r * r + g * g + b * b;
          if (distance < nearest) nearest = distance;
          if (nearest <= bestDistance) break;
        }
        if (nearest > bestDistance) {
          best = candidate;
          bestDistance = nearest;
        }
      }
      _palette.add(best);
      _used.add(best.toARGB32());
    }
    return _palette[index];
  }

  // Sample hue, saturation and brightness independently and deterministically.
  static Color _color(int index) => HSVColor.fromAHSV(
    1,
    (154 + index * 137.507764) % 360,
    .49 + (index * .414214 + .31) % .49,
    .54 + (index * .73205 + .22) % .44,
  ).toColor();
}
