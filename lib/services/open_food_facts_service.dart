import 'dart:convert';
import 'package:http/http.dart' as http;
import '../data/food_catalog.dart';

/// Servicio ligero para buscar alimentos en Open Food Facts (API pública v1/search).
/// Se usa como complemento online al catálogo local [FoodCatalog].
class OpenFoodFactsService {
  OpenFoodFactsService._();

  static const _userAgent = 'VigoriaFit/1.6.2 (Android; Flutter)';
  static const _timeout = Duration(seconds: 14);

  /// Busca productos por texto en Open Food Facts y los convierte a [FoodCatalogItem]
  /// con referencia por 100 g. Reintenta una vez ante timeout o error transitorio.
  static Future<List<FoodCatalogItem>> search(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];

    var items = await _fetch(q);
    if (items.isEmpty && q.contains(' ')) {
      final words = q
          .split(RegExp(r'\s+'))
          .where((w) => w.length >= 3)
          .toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      if (words.isNotEmpty) {
        items = await _fetch(words.first);
      }
    }
    return items;
  }

  static Future<List<FoodCatalogItem>> _fetch(String q) async {
    final uri = Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
      'search_terms': q,
      'search_simple': '1',
      'action': 'process',
      'json': '1',
      'page_size': '30',
      'fields': 'code,product_name,product_name_es,brands,nutriments,categories_tags,quantity',
    });

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await http
            .get(uri, headers: {'User-Agent': _userAgent})
            .timeout(_timeout);
        if (res.statusCode != 200) {
          if (attempt == 0) continue;
          return const [];
        }

        final data = jsonDecode(res.body);
        if (data is! Map<String, dynamic>) return const [];
        final products = data['products'];
        if (products is! List) return const [];

        final items = <FoodCatalogItem>[];
        for (final raw in products) {
          if (raw is! Map<String, dynamic>) continue;
          final item = _parseProduct(raw);
          if (item != null) items.add(item);
        }
        return items;
      } catch (_) {
        if (attempt == 0) continue;
        return const [];
      }
    }
    return const [];
  }

  static FoodCatalogItem? _parseProduct(Map<String, dynamic> p) {
    final code = (p['code'] ?? '').toString().trim();
    final nameEs = (p['product_name_es'] ?? '').toString().trim();
    final nameGen = (p['product_name'] ?? '').toString().trim();
    final rawName = nameEs.isNotEmpty ? nameEs : nameGen;
    if (rawName.isEmpty || code.isEmpty) return null;

    final brands = (p['brands'] ?? '').toString().trim();
    final fullName = brands.isNotEmpty ? '$rawName ($brands)' : rawName;

    final n = p['nutriments'];
    if (n is! Map<String, dynamic>) return null;

    var kcal = _num(n['energy-kcal_100g']) ??
        ((_num(n['energy_100g']) ?? 0) / 4.184);
    final protein = _num(n['proteins_100g']) ?? 0;
    final carbs = _num(n['carbohydrates_100g']) ?? 0;
    final fat = _num(n['fat_100g']) ?? 0;

    // Validación física: 1g P=4 kcal, 1g C=4 kcal, 1g F=9 kcal.
    // Si Open Food Facts trae kcal corruptas (ej. 433 kcal con 0g macros en bebida zero,
    // o >900 kcal/100g), se recalcula desde los macronutrientes.
    final macroKcal = (protein * 4) + (carbs * 4) + (fat * 9);
    if (kcal > 900 || (kcal > 50 && macroKcal < 10) || (macroKcal > 0 && kcal > macroKcal * 2.5)) {
      kcal = macroKcal;
    }

    if (kcal <= 0 && protein <= 0 && carbs <= 0 && fat <= 0) return null;

    final isDrink = _isBeverage(rawName, p);

    return FoodCatalogItem(
      id: 'off_$code',
      name: fullName,
      brand: brands.isNotEmpty ? brands : null,
      preparation: 'Open Food Facts',
      refQty: 100,
      refUnit: isDrink ? 'ml' : 'g',
      kcal: kcal,
      proteinG: protein,
      carbsG: carbs,
      fatG: fat,
      source: 'Open Food Facts #$code',
    );
  }

  static bool _isBeverage(String name, Map<String, dynamic> p) {
    final cats = p['categories_tags'];
    if (cats is List) {
      for (final c in cats) {
        final s = c.toString().toLowerCase();
        if (s.contains('beverage') || s.contains('drink') || s.contains('bebida')) {
          return true;
        }
      }
    }
    final qty = (p['quantity'] ?? '').toString().toLowerCase();
    if (RegExp(r'\b\d+(\.\d+)?\s*(ml|l|cl)\b').hasMatch(qty)) return true;

    final lower = name.toLowerCase();
    const keywords = [
      'bebida', 'energética', 'energetica', 'energy drink', 'drink',
      'jugo', 'zumo', 'juice', 'leche', 'milk', 'agua', 'water',
      'refresco', 'soda', 'cola', 'néctar', 'nectar', 'batido', 'smoothie',
    ];
    return keywords.any(lower.contains);
  }

  static double? _num(dynamic v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.replaceAll(',', '.'));
    return null;
  }
}
