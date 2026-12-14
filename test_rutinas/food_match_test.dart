/// Coincidencia del escáner de comida con el catálogo: evitar falsos
/// positivos como "Bebida energética" → "Atún en agua" (121 g de proteína).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/services/ai_adapter.dart';

void main() {
  String? match(String name) => matchCatalogForTest(name)?.id;

  test('bebida energética NO es atún (caso real reportado)', () {
    expect(match('Bebida energética Score Gorilla'), isNull);
    expect(match('Energética'), isNull);
    expect(match('Red Bull energy drink'), isNull);
  });

  test('palabras genéricas solas no calzan con nada', () {
    expect(match('Agua mineral'), isNull);
    expect(match('Jugo natural'), isNull);
    expect(match('Sushi especial'), isNull);
  });

  test('sigue encontrando los alimentos correctos', () {
    expect(match('pollo'), 'pollo_pechuga_cocida');
    expect(match('Pechuga de pollo'), 'pollo_pechuga_cocida');
    expect(match('Arroz cocido'), 'arroz_cocido');
    expect(match('Atún en lata'), 'atun_agua');
    expect(match('Huevos revueltos'), 'huevo_cocido');
    expect(match('Plátano'), 'platano');
    expect(match('Yogur natural'), 'yogurt_natural');
    expect(match('Salmón a la plancha'), 'salmon_cocido');
  });

  test('el parser marca fromCatalog=false para la bebida energética', () {
    final r = parseAnalysisForTest(
      '{"items":[{"name":"Bebida energética Score Gorilla","qty":473,"unit":"ml",'
      '"kcal":220,"protein":0,"carbs":54,"fat":0}]}',
      'req',
    );
    final p = r.proposals.single;
    expect(p.fromCatalog, isFalse);
    expect(p.catalogId, isNull);
    expect(p.proteinEstimated, 0);
  });
}
