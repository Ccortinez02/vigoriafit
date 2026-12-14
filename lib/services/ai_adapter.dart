import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:firebase_ai/firebase_ai.dart';

import '../core/ai_config.dart';
import '../data/food_catalog.dart';

/// Tipos de error del servicio de IA.
enum AiError { noConfig, noNetwork, timeout, quota, blocked, invalidResponse, unknown }

class AiException implements Exception {
  final AiError kind;
  final String? detail;
  const AiException(this.kind, [this.detail]);

  @override
  String toString() => 'AiException(${kind.name}${detail != null ? ": $detail" : ""})';
}

/// Propuesta de alimento devuelta por el análisis de imagen.
class FoodProposal {
  final String suggestedName;
  final String? catalogId;
  final double estimatedQty;
  final String estimatedUnit;
  final double? kcalEstimated;
  final double? proteinEstimated;
  final double? carbsEstimated;
  final double? fatEstimated;
  final bool fromCatalog;
  final String? note;

  const FoodProposal({
    required this.suggestedName,
    this.catalogId,
    required this.estimatedQty,
    required this.estimatedUnit,
    this.kcalEstimated,
    this.proteinEstimated,
    this.carbsEstimated,
    this.fatEstimated,
    this.fromCatalog = false,
    this.note,
  });

  FoodProposal copyWith({
    String? suggestedName,
    double? estimatedQty,
    String? estimatedUnit,
    double? kcalEstimated,
    double? proteinEstimated,
    double? carbsEstimated,
    double? fatEstimated,
    String? note,
  }) => FoodProposal(
    suggestedName:    suggestedName    ?? this.suggestedName,
    catalogId:        catalogId,
    estimatedQty:     estimatedQty     ?? this.estimatedQty,
    estimatedUnit:    estimatedUnit    ?? this.estimatedUnit,
    kcalEstimated:    kcalEstimated    ?? this.kcalEstimated,
    proteinEstimated: proteinEstimated ?? this.proteinEstimated,
    carbsEstimated:   carbsEstimated   ?? this.carbsEstimated,
    fatEstimated:     fatEstimated     ?? this.fatEstimated,
    fromCatalog:      fromCatalog,
    note:             note             ?? this.note,
  );
}

class FoodAnalysisResult {
  final String requestId;
  final List<FoodProposal> proposals;
  final String? rawResponse;
  final bool isPartial;

  const FoodAnalysisResult({
    required this.requestId,
    required this.proposals,
    this.rawResponse,
    this.isPartial = false,
  });
}

typedef ChatMessage = ({String role, String text});

abstract class AiAdapter {
  Future<String> chat(
    String systemPrompt,
    List<ChatMessage> history,
    String userMessage, {
    String? requestId,
    Duration timeout,
  });

  Future<FoodAnalysisResult> analyzeFood(
    Uint8List imageBytes, {
    String? requestId,
    Duration timeout,
  });

  bool get isConfigured;
}

/// Capacidad opcional: generar JSON restringido a un esquema (salida
/// estructurada). Separada de [AiAdapter] para no obligar a todas sus
/// implementaciones (p. ej. adaptadores de prueba) a soportarla.
abstract class JsonAiAdapter {
  /// Devuelve el texto JSON crudo; quien llama debe validarlo.
  Future<String> generateJson(
    String prompt,
    Schema schema, {
    String? requestId,
    Duration timeout,
  });
}

// ── Esquema de respuesta estructurada para análisis de comida ─────────────────

/// Esquema JSON que el modelo debe respetar al analizar imágenes de comida.
/// Con responseSchema el modelo está restringido a este formato — no puede
/// incluir texto libre fuera del JSON ni campos adicionales.
final _foodResponseSchema = Schema.object(
  properties: {
    'items': Schema.array(
      items: Schema.object(
        properties: {
          'name':    Schema.string(description: 'Nombre corto del alimento en español'),
          'qty':     Schema.number(description: 'Cantidad estimada, positiva'),
          'unit':    Schema.enumString(
                       enumValues: ['g', 'ml', 'unidad'],
                       description: 'Unidad de medida',
                     ),
          // Los nutrientes son opcionales: omitir si no hay estimación confiable.
          'kcal':    Schema.number(description: 'Calorías estimadas'),
          'protein': Schema.number(description: 'Proteína en gramos'),
          'carbs':   Schema.number(description: 'Carbohidratos en gramos'),
          'fat':     Schema.number(description: 'Grasa en gramos'),
        },
        // name/qty/unit son requeridos; nutrientes son opcionales.
        optionalProperties: ['kcal', 'protein', 'carbs', 'fat'],
      ),
      description: 'Lista de alimentos identificados, vacía si no hay comida',
    ),
  },
  // items es el único campo requerido del objeto raíz.
);

// ── Adaptador real (Firebase AI Logic) ───────────────────────────────────────

class GeminiAdapter implements AiAdapter, JsonAiAdapter {
  /// Firebase AI Logic siempre está configurado cuando Firebase está inicializado.
  /// No requiere API key en el cliente: la autenticación la gestiona Firebase Auth.
  @override
  bool get isConfigured => true;

  GenerativeModel _chatModel(String systemPrompt) =>
      FirebaseAI.googleAI().generativeModel(
        model: kGeminiModel,
        systemInstruction: Content.system(systemPrompt),
        generationConfig: GenerationConfig(maxOutputTokens: 500, temperature: 0.7),
      );

  /// Modelo de visión con salida estructurada (responseSchema).
  /// El modelo devuelve directamente JSON válido según [_foodResponseSchema];
  /// no puede incluir texto libre fuera del JSON.
  GenerativeModel _visionModel() =>
      FirebaseAI.googleAI().generativeModel(
        model: kGeminiModel,
        generationConfig: GenerationConfig(
          temperature: 0.2,
          responseMimeType: 'application/json',
          responseSchema: _foodResponseSchema,
        ),
      );

  @override
  Future<String> chat(
    String systemPrompt,
    List<ChatMessage> history,
    String userMessage, {
    String? requestId,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      final model = _chatModel(systemPrompt);
      final geminiHistory = history.map((m) =>
        m.role == 'user'
          ? Content('user', [TextPart(m.text)])
          : Content.model([TextPart(m.text)]),
      ).toList();
      final chat = model.startChat(history: geminiHistory);
      final res = await chat.sendMessage(Content.text(userMessage)).timeout(timeout);
      if (res.promptFeedback?.blockReason != null) {
        throw const AiException(AiError.blocked);
      }
      final text = res.text?.trim();
      if (text == null || text.isEmpty) throw const AiException(AiError.invalidResponse);
      return text;
    } on AiException {
      rethrow;
    } on TimeoutException {
      throw const AiException(AiError.timeout);
    } on SocketException {
      throw const AiException(AiError.noNetwork);
    } on InvalidApiKey catch (e) {
      throw AiException(AiError.noConfig, e.toString());
    } on FirebaseAIException catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('quota') || msg.contains('resource_exhausted') || msg.contains('429')
          || msg.contains('prepayment') || msg.contains('credits') || msg.contains('billing')) {
        throw const AiException(AiError.quota);
      }
      if (msg.contains('404') || msg.contains('not found') || msg.contains('not supported')) {
        throw AiException(AiError.noConfig, 'Modelo $kGeminiModel no disponible');
      }
      if (msg.contains('api_not_enabled') || msg.contains('service') || msg.contains('403')
          || msg.contains('app check') || msg.contains('permission')) {
        throw const AiException(AiError.noConfig);
      }
      throw const AiException(AiError.unknown);
    } catch (e) {
      if (e is AiException) rethrow;
      throw const AiException(AiError.unknown);
    }
  }

  @override
  Future<FoodAnalysisResult> analyzeFood(
    Uint8List imageBytes, {
    String? requestId,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    // Prompt simplificado: el modelo está restringido al esquema JSON por responseSchema.
    const prompt =
        'Eres un nutricionista chileno. Analiza esta foto de comida.\n'
        'Identifica hasta 5 alimentos visibles con sus cantidades estimadas.\n'
        'qty debe ser positivo. Omite un campo de nutriente si no puedes estimarlo.\n'
        'Si la imagen no contiene comida, devuelve items vacío.';
    try {
      final model = _visionModel();
      final res = await model.generateContent([
        Content.multi([TextPart(prompt), InlineDataPart('image/jpeg', imageBytes)]),
      ]).timeout(timeout);
      if (res.promptFeedback?.blockReason != null) {
        throw const AiException(AiError.blocked);
      }
      final raw = res.text?.trim() ?? '';
      return _parseAnalysis(raw, requestId ?? 'gemini');
    } on AiException {
      rethrow;
    } on TimeoutException {
      throw const AiException(AiError.timeout);
    } on SocketException {
      throw const AiException(AiError.noNetwork);
    } on InvalidApiKey catch (e) {
      throw AiException(AiError.noConfig, e.toString());
    } on FirebaseAIException catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('quota') || msg.contains('resource_exhausted') || msg.contains('429')
          || msg.contains('prepayment') || msg.contains('credits') || msg.contains('billing')) {
        throw const AiException(AiError.quota);
      }
      if (msg.contains('404') || msg.contains('not found') || msg.contains('not supported')) {
        throw AiException(AiError.noConfig, 'Modelo $kGeminiModel no disponible');
      }
      if (msg.contains('api_not_enabled') || msg.contains('service') || msg.contains('403')
          || msg.contains('app check') || msg.contains('permission')) {
        throw const AiException(AiError.noConfig);
      }
      throw const AiException(AiError.unknown);
    } catch (e) {
      if (e is AiException) rethrow;
      throw const AiException(AiError.unknown);
    }
  }

  @override
  Future<String> generateJson(
    String prompt,
    Schema schema, {
    String? requestId,
    Duration timeout = const Duration(seconds: 40),
  }) async {
    try {
      final model = FirebaseAI.googleAI().generativeModel(
        model: kGeminiModel,
        generationConfig: GenerationConfig(
          temperature: 0.6,
          responseMimeType: 'application/json',
          responseSchema: schema,
        ),
      );
      final res =
          await model.generateContent([Content.text(prompt)]).timeout(timeout);
      if (res.promptFeedback?.blockReason != null) {
        throw const AiException(AiError.blocked);
      }
      final text = res.text?.trim();
      if (text == null || text.isEmpty) {
        throw const AiException(AiError.invalidResponse, 'empty response');
      }
      return text;
    } on AiException {
      rethrow;
    } on TimeoutException {
      throw const AiException(AiError.timeout);
    } on SocketException {
      throw const AiException(AiError.noNetwork);
    } on InvalidApiKey catch (e) {
      throw AiException(AiError.noConfig, e.toString());
    } on FirebaseAIException catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('quota') || msg.contains('resource_exhausted') || msg.contains('429')) {
        throw AiException(AiError.quota, e.toString());
      }
      if (msg.contains('404') || msg.contains('not found') || msg.contains('not supported')) {
        throw AiException(AiError.noConfig, 'Modelo $kGeminiModel no disponible: ${e.toString()}');
      }
      if (msg.contains('api_not_enabled') || msg.contains('service') || msg.contains('403')
          || msg.contains('app check') || msg.contains('permission')) {
        throw AiException(AiError.noConfig, e.toString());
      }
      throw AiException(AiError.unknown, e.toString());
    } catch (e) {
      throw AiException(AiError.unknown, e.toString());
    }
  }
}

// ── Adaptador simulado (tests) ────────────────────────────────────────────────

class MockAiAdapter implements AiAdapter, JsonAiAdapter {
  AiError? injectError;
  String chatResponse;
  FoodAnalysisResult? foodResponse;
  String jsonResponse;
  Duration delay;

  /// Último prompt recibido por [generateJson] (para pruebas).
  String? lastJsonPrompt;

  MockAiAdapter({
    this.injectError,
    this.chatResponse = 'Respuesta simulada del coach.',
    this.foodResponse,
    this.jsonResponse = '{}',
    this.delay = Duration.zero,
  });

  @override
  Future<String> generateJson(
    String prompt,
    Schema schema, {
    String? requestId,
    Duration timeout = const Duration(seconds: 40),
  }) async {
    lastJsonPrompt = prompt;
    if (delay > Duration.zero) await Future.delayed(delay);
    if (injectError != null) throw AiException(injectError!);
    return jsonResponse;
  }

  @override
  bool get isConfigured => injectError != AiError.noConfig;

  @override
  Future<String> chat(
    String systemPrompt,
    List<ChatMessage> history,
    String userMessage, {
    String? requestId,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (delay > Duration.zero) await Future.delayed(delay);
    if (injectError != null) throw AiException(injectError!);
    return chatResponse;
  }

  @override
  Future<FoodAnalysisResult> analyzeFood(
    Uint8List imageBytes, {
    String? requestId,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    if (delay > Duration.zero) await Future.delayed(delay);
    if (injectError != null) throw AiException(injectError!);
    return foodResponse ??
        FoodAnalysisResult(
          requestId: requestId ?? 'mock',
          proposals: [
            const FoodProposal(
              suggestedName: 'Comida simulada',
              estimatedQty: 100,
              estimatedUnit: 'g',
              kcalEstimated: 200,
              proteinEstimated: 15,
              carbsEstimated: 20,
              fatEstimated: 5,
            ),
          ],
        );
  }
}

// ── Parseador de respuesta de análisis de imagen ──────────────────────────────

/// Expuesto para pruebas unitarias.
// ignore: non_constant_identifier_names
FoodAnalysisResult parseAnalysisForTest(String raw, String requestId) =>
    _parseAnalysis(raw, requestId);

FoodAnalysisResult _parseAnalysis(String raw, String requestId) {
  if (raw.isEmpty) throw const AiException(AiError.invalidResponse, 'empty response');

  final match = RegExp(r'\{[\s\S]*\}').firstMatch(raw);
  if (match == null) throw const AiException(AiError.invalidResponse, 'no JSON found');

  Map<String, dynamic> json;
  try {
    json = jsonDecode(match.group(0)!) as Map<String, dynamic>;
  } catch (_) {
    throw const AiException(AiError.invalidResponse, 'JSON parse failed');
  }

  final items = json['items'];
  if (items == null || items is! List) {
    throw const AiException(AiError.invalidResponse, 'missing items array');
  }
  if (items.length > 5) {
    throw const AiException(AiError.invalidResponse, 'too many items (max 5)');
  }

  final proposals = <FoodProposal>[];
  for (final item in items) {
    if (item is! Map<String, dynamic>) {
      throw const AiException(AiError.invalidResponse, 'item not an object');
    }
    final name = item['name'];
    if (name == null || name is! String || name.trim().isEmpty) {
      throw const AiException(AiError.invalidResponse, 'missing name');
    }
    final qtyRaw = item['qty'];
    if (qtyRaw == null || qtyRaw is! num) {
      throw const AiException(AiError.invalidResponse, 'invalid qty type');
    }
    final qty = qtyRaw.toDouble();
    if (!qty.isFinite || qty <= 0) {
      throw const AiException(AiError.invalidResponse, 'qty must be > 0');
    }
    final unit = (item['unit'] ?? 'g').toString();
    if (!['g', 'ml', 'unidad'].contains(unit)) {
      throw const AiException(AiError.invalidResponse, 'unsupported unit');
    }

    double? safeNum(String key) {
      final v = item[key];
      if (v == null) return null;
      if (v is! num) throw const AiException(AiError.invalidResponse, 'invalid numeric field');
      final d = v.toDouble();
      if (!d.isFinite || d < 0) throw const AiException(AiError.invalidResponse, 'negative nutrient value');
      return d;
    }

    final kcal    = safeNum('kcal');
    final protein = safeNum('protein');
    final carbs   = safeNum('carbs');
    final fat     = safeNum('fat');

    // Sanity: kcal absolute cap (pure fat ≈ 9 kcal/g; nothing realistic exceeds
    // 9000 kcal for a single food item in any reasonable serving).
    if (kcal != null && kcal > 9000) {
      throw const AiException(AiError.invalidResponse, 'kcal > 9000: disproportionate');
    }
    // Density cap for measured units: even pure fat is <9.5 kcal/g.
    if (kcal != null && (unit == 'g' || unit == 'ml') && kcal > qty * 10) {
      throw const AiException(AiError.invalidResponse, 'kcal density > 10 kcal/unit: disproportionate');
    }

    final catalogMatch = _matchCatalog(name);
    proposals.add(FoodProposal(
      suggestedName:    name,
      catalogId:        catalogMatch?.id,
      estimatedQty:     qty,
      estimatedUnit:    unit,
      kcalEstimated:    kcal,
      proteinEstimated: protein,
      carbsEstimated:   carbs,
      fatEstimated:     fat,
      fromCatalog:      catalogMatch != null,
    ));
  }

  return FoodAnalysisResult(
    requestId:   requestId,
    proposals:   proposals,
    rawResponse: raw,
    isPartial:   false,
  );
}

/// Expuesto para pruebas unitarias.
FoodCatalogItem? matchCatalogForTest(String name) => _matchCatalog(name);

/// Palabras que no identifican un alimento por sí solas: artículos y
/// preposiciones ("en", "de"…) y calificativos genéricos ("agua", "cocido"…).
/// Antes se comparaban por substring y "en" (de "Atún en agua") calzaba con
/// "energética", convirtiendo una bebida energética en atún.
const _catalogStopwords = {
  'de', 'del', 'en', 'con', 'sin', 'la', 'el', 'los', 'las', 'al', 'y', 'a',
  'un', 'una', 'por', 'para', 'o',
  'agua', 'natural', 'fresco', 'fresca', 'entero', 'entera', 'blanco',
  'blanca', 'cocido', 'cocida', 'crudo', 'cruda', 'integral', 'atlantico',
};

String _normFood(String s) => s
    .toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll('ú', 'u')
    .replaceAll('ü', 'u')
    .replaceAll('ñ', 'n');

Set<String> _foodTokens(String s) => _normFood(s)
    .split(RegExp(r'[^a-z]+'))
    .where((w) => w.length >= 3 && !_catalogStopwords.contains(w))
    .toSet();

/// Misma palabra, tolerando plural ("huevo"/"huevos", "pan"/"panes") y
/// variantes largas ("yogur"/"yogurt"). Nunca por substring corto.
bool _sameFoodWord(String a, String b) {
  if (a == b) return true;
  if (a == '${b}s' || b == '${a}s' || a == '${b}es' || b == '${a}es') return true;
  final short = a.length <= b.length ? a : b;
  final long = a.length <= b.length ? b : a;
  return short.length >= 5 && long.startsWith(short) && long.length - short.length <= 1;
}

/// Busca el alimento del catálogo que corresponde al nombre devuelto por la
/// IA. Gana el que comparta más palabras significativas; null si ninguno.
FoodCatalogItem? _matchCatalog(String name) {
  final words = _foodTokens(name);
  if (words.isEmpty) return null;
  FoodCatalogItem? best;
  var bestScore = 0;
  for (final item in FoodCatalog.all) {
    final itemTokens = {
      ..._foodTokens(item.name),
      ..._foodTokens(item.id.replaceAll('_', ' ')),
    };
    final score = itemTokens.where((t) => words.any((w) => _sameFoodWord(w, t))).length;
    if (score > bestScore) {
      best = item;
      bestScore = score;
    }
  }
  return best;
}
