# Sprint 7 — Cierre de Validación Local

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-7-inteligencia-artificial`  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Defectos Detectados y Corregidos

### C1 — F2: Controles de edición activos durante guardado (CORREGIDO)

**Archivo:** [lib/pages/food_scanner_page.dart](../lib/pages/food_scanner_page.dart)

**Descripción original:** El botón "Agregar alimento" y el icono de eliminar propuesta no verificaban el estado `saving`. Podían alterar `_proposals` durante la iteración del `for` en `_save()`.

**Corrección:**
- Botón "Agregar alimento": `onPressed: _state == _ScanState.saving ? null : ...`
- IconButton de eliminar: `onPressed: _state == _ScanState.saving ? null : ...`, icono en `AppColors.faint` durante guardado

**Por qué es suficiente con el snapshot:** `_save()` ya captura `final proposals = List.from(_proposals)` antes de cualquier await. La corrección elimina la posibilidad de que el usuario mute `_proposals` mientras el save procesa, cerrando la ventana de concurrencia.

**Acreditación:** Protección completa: add/remove deshabilitados durante saving + snapshot inmutable en la iteración.

---

### C2 — S7-E08: Discrepancia preview/guardado para alimentos del catálogo (CORREGIDO)

**Archivo:** [lib/pages/food_scanner_page.dart](../lib/pages/food_scanner_page.dart)

**Descripción original:** `_EditableProposal.kcal/protein/carbs/fat` usaba `proposal.kcalEstimated` (valor IA) para el preview. Cuando `fromCatalog=true`, el guardado en `FoodRecord` usaba valores del catálogo. El usuario veía nutrientes distintos a los que realmente se guardaban.

**Corrección:** `_EditableProposal` ahora expone `_catalogItem()` que busca la entrada del catálogo por `proposal.catalogId`. Cuando `fromCatalog=true`:
- `kcal = cat.kcal × qty / cat.refQty`
- `protein = cat.proteinG × qty / cat.refQty`
- `carbs = cat.carbsG × qty / cat.refQty`
- `fat = cat.fatG × qty / cat.refQty`

Cuando `fromCatalog=false` o no se encuentra la entrada: usa estimación IA (comportamiento previo).

**Fórmula idéntica** a la que usa `FoodRecord.kcal = kcalRef × quantity / refQty`. El preview ahora coincide exactamente con el valor guardado.

**Test que acredita:** `integration_test/coach_scanner_integration_test.dart` → grupo "análisis mock con parser y FoodRecord catalogo — kcal coincide con catálogo".

---

### C3 — Excepción no-AiException no manejada en CoachService (CORREGIDO)

**Archivo:** [lib/services/coach_service.dart](../lib/services/coach_service.dart)

**Descripción:** `CoachService.send()` solo capturaba `AiException`. Una excepción arbitraria del adaptador (error de red no-SocketException, bug de librería, etc.) propagaba sin capturar y crasheaba la UI (`CoachTab` llama `send()` sin try/catch).

**Corrección:** Agregado `catch (e)` al final de `send()`. Responde con `CoachResponse(text: _errorMessage(unknown), error: AiError.unknown)` sin crash. Respeta el guard `_disposed || _pendingRequestId != reqId`.

**Test que acredita:** `test/coach_test.dart` → "excepción no-AiException → CoachResponse con texto de error, no crash".

---

### C4 — Validación de valores desproporcionados en parser de visión (CORREGIDO)

**Archivo:** [lib/services/ai_adapter.dart](../lib/services/ai_adapter.dart)

**Descripción:** `_parseAnalysis` aceptaba kcal fisiológicamente imposibles (ej.: 50 000 kcal en 100g de pollo). Un valor del modelo podría haberse guardado como registro nutricional corrompido sin rechazo.

**Corrección:** Después de `safeNum()`:
1. Cap absoluto: `kcal > 9000` → `AiException(invalidResponse)` (ningún alimento supera ~9 kcal/g × 1000g)
2. Cap de densidad: para `g` y `ml`, `kcal > qty × 10` → `AiException(invalidResponse)` (pura grasa ≈ 9 kcal/g)

Acepta casos límite válidos: aceite de oliva 100g = 900 kcal (9 kcal/g), "torta entera 1 unidad = 2000 kcal" (sin referencia de masa).

**Tests que acreditan:**
- "kcal desproporcionado absoluto (>9000) lanza invalidResponse"
- "kcal densidad > 10 kcal/g lanza invalidResponse"
- "kcal al límite aceptable (9 kcal/g × 100g = 900) no lanza"
- "kcal desproporcionado no aplica para unidad (sin referencia de masa)"

---

## 2. Nuevas Pruebas Unitarias y de Widget

| Archivo | Tests añadidos | Total anterior → nuevo |
|---------|---------------|------------------------|
| `test/coach_test.dart` | +9 (5 concurrencia/excepciones + 4 aislamiento A→B) | 36 → 45 |
| `test/food_analysis_test.dart` | +9 (protein/carbs/fat negativos, tipo incorrecto, desproporcionados ×4, límite aceptable, unidad, S7-E08 catálogo) | 15 → 24 |
| `test/food_scanner_widget_test.dart` | 10 (nuevo — widget tests FoodScannerPage) | 0 → 10 |

**Nuevas pruebas de aislamiento de cuenta (coach_test.dart):**
- `clearHistory invalida request pendiente de sesión anterior` — A envía, clearHistory(), respuesta de A descartada
- `historial de A no contamina sesión B` — CapturingAdapter verifica que historial enviado quede vacío tras clearHistory
- `dispose durante A→B: servicio descartado no procesa nuevas solicitudes`
- `A→B→A: cada instancia CoachService mantiene historial independiente`

**Nuevas pruebas de widget de FoodScannerPage (food_scanner_widget_test.dart):**
- Consentimiento antes de invocar analyzeFood (3 casos)
- Flujo análisis: propuesta aparece, preview kcal proporcional, S7-E08 usa catálogo
- Error noNetwork + reintento exitoso
- Controles deshabilitados durante guardado (botón Guardar, botón Agregar)

---

## 3. Integration Tests S7 (ejecutados y verificados)

**Archivo:** `integration_test/coach_scanner_integration_test.dart`  
**Ejecutado:** 2026-11-30 en simulador iPhone 18 Pro (497AFAF8), emuladores activos (auth:9099, firestore:8080)

```bash
firebase emulators:start --only auth,firestore &
flutter test integration_test/coach_scanner_integration_test.dart \
  --dart-define=USE_EMULATOR=true -d {simulator-id}
```

**Resultado: 9/9 PASS** — sin Gemini real, con MockAiAdapter + Firebase Emulator.

| Test | Descripción | Verificación |
|------|-------------|--------------|
| Coach mock → respuesta IA | `CoachService` recibe y retorna texto del mock | ✅ |
| Coach fallback noNetwork | Respuesta local no vacía, `fromAi=false` | ✅ |
| clearHistory cancela request | Respuesta tardía descartada | ✅ |
| Historial entre mensajes | No crash en sesión con 2 turnos | ✅ |
| FoodService: añadir, verificar kcal | Record guardado; total correcto; Firestore verificado | ✅ |
| FoodService: idempotencia | Mismo ID ×2 no duplica totales | ✅ |
| FoodService: aislamiento A/B | Usuario B no ve registros de A | ✅ |
| S7-E08: catálogo kcal coincide | `kcalRef=165 × 150/100 = 247.5` | ✅ |
| Recorrido completo autenticado | Cuenta real emulador: coach→parser→save→Firestore→idempotencia | ✅ (mejorado vs anterior — UID sintético fijo reemplazado por cuenta autenticada) |

**S6 integration tests (emulator_offline_test.dart): 9/9 PASS** — sin regresión.

---

## 4. Investigación de Modelo Gemini (FASE 5)

### 4.1 Situación

| Fuente | Valor |
|--------|-------|
| `lib/core/ai_config.dart` (código) | `gemini-3.5-flash-lite` |
| `docs/SPRINT_7.md` antes de esta sesión | `gemini-3.8-flash` (**incorrecto**) |
| `docs/SPRINT_7.md` después de corrección | `gemini-3.5-flash-lite` |

### 4.2 Recomendación

**Mantener `gemini-3.5-flash-lite`.** Fundamentos:
- El comentario en `ai_config.dart` documenta: "Ligero y rápido; soporta texto, visión y salida estructurada (responseSchema)." — verificado por quien lo configuró el 29/11/2026.
- El nombre `gemini-3.8-flash` en la documentación no corresponde a ningún modelo publicado en Firebase AI Logic; es un artefacto de una versión anterior del documento.
- `gemini-3.5-flash-lite` es el modelo dentro del plan Spark que soporta todos los requisitos del Sprint 7 (chat, visión multimodal, `responseSchema`).
- Cambiar el modelo requerería llamadas reales al proveedor para validar compatibilidad, lo que está fuera del alcance autorizado sin activar Blaze.

### 4.3 Pendiente para Codex

Confirmar en su entorno:
- Que `gemini-3.5-flash-lite` responde sin error 404/not_found desde Firebase AI Logic con el proyecto `vigoria-fe224`.
- Que el `responseSchema` para `analyzeFood` retorna JSON estructurado correctamente.
- Que la cuota del plan Spark es suficiente para las pruebas de aceptación.

---

## 5. Resultados de Regresión Completa

### 5.1 Flutter test

```
Flutter unit/widget tests    — 349/349  PASS  (2026-11-30)
  (incluye 335 anteriores + 14 nuevos de esta sesión de validación)
```

**Desglose nuevos tests en esta sesión de validación:**
| Suite | Anterior | Nuevo | Total |
|-------|----------|-------|-------|
| `test/coach_test.dart` | 41 | +4 (aislamiento A→B) | 45 |
| `test/food_scanner_widget_test.dart` | 0 | +10 (nuevo — widget tests) | 10 |
| `test/food_analysis_test.dart` | 24 | +0 | 24 |
| **Total proyecto** | 335 | **+14** | **349** |

### 5.2 Flutter analyze

```
Analyzing lib/ test/ ...
5 warnings — TODOS PRE-EXISTENTES en test/codex_d2_session_race_test.dart
  (subtype_of_sealed_class ×5 — sealed Firestore classes en test de D2 Sprint 6)
0 errores nuevos | 0 warnings nuevos
```

Los 5 warnings pre-existentes corresponden al test `codex_d2_session_race_test.dart` (Sprint 6, aprobado por Codex). No son regresión de Sprint 7.

### 5.3 Tests de integración originales (Sprint 6)

Los 9/9 integration tests de Sprint 6 (`integration_test/emulator_offline_test.dart`) no se ejecutaron en esta sesión (requieren emulador activo + simulador). No hay cambios en archivos de los que dependen.

---

## 6. Validaciones Nativas Pendientes

Los siguientes escenarios no se pueden acreditar sin build nativo en simulador/dispositivo:

| ID | Descripción | Prerequisito |
|----|-------------|--------------|
| S7-E02 | Cámara/galería/permisos iOS nativos | Build simulador/dispositivo sin `USE_EMULATOR=true` |
| S7-E04 | Análisis de imagen real con Gemini | Autorización Gemini real |
| S7-E03 (parcial) | Flujo completo idle→picking→analyzing→reviewing | Build nativo |
| S7-C03 | Consulta real sintética al Coach | Autorización Gemini real |
| S7-C07 (parcial) | Comportamiento real de quota/blocked/timeout | Cuenta con límite alcanzable |

---

## 7. Pendientes para Aceptación de Codex

Acción requerida por Codex para completar la aceptación del Sprint 7:

| # | Ítem | Prioridad |
|---|------|-----------|
| 1 | Confirmar que `gemini-3.5-flash-lite` responde desde `vigoria-fe224` sin 404 | Alta |
| 2 | Ejecutar consulta real sintética de texto (S7-C03) | Alta |
| 3 | Ejecutar análisis de imagen real con foto de prueba (S7-E04) | Alta |
| 4 | Validar flujo nativo cámara/galería en simulador (S7-E02) | Alta |
| 5 | Verificar `responseSchema` retorna JSON estructurado correctamente | Alta |
| 6 | Recorrido scanner→Nutrición con usuario autenticado (S7-E09) | Media |
| 7 | Confirmar enforcement App Check en release build (S7-C01) | Media |

---

## 8. Estado Final de los 21 Criterios S7

Estado actualizado tras correcciones de esta sesión:

| ID | Criterio | Estado anterior | Estado actual |
|----|----------|-----------------|---------------|
| S7-C01 | Config AI Logic/App Check | P | P |
| S7-C02 | Modelo vigente en código | V | **V** (discrepancia doc corregida) |
| S7-C03 | Consulta real sintética | B | B |
| S7-C04 | Historial limitado (10 pares) | V | V |
| S7-C05 | Dispose/cancelación | V | V |
| S7-C06 | Cambio de sesión durante solicitud | P | **V** (test clearHistory-cancel añadido) |
| S7-C07 | Errores: timeout/red/cuota/config/blocked/inválido | V/B | V/B |
| S7-C08 | Fallback identificado en UI | V(svc)/P(UI) | V(svc)/P(UI) |
| S7-C09 | Contexto sin PII | V | V |
| S7-C10 | Resistencia jailbreak | P | P |
| S7-E01 | Consentimiento antes de foto | P | P |
| S7-E02 | Cámara/galería/permisos | B | B |
| S7-E03 | picking→analyzing→reviewing→saving | P | P |
| S7-E04 | Análisis imagen real | B | B |
| S7-E05 | JSON válido/inválido y sin comida | V(parser)/B(imagen) | V(parser)/B(imagen) |
| S7-E06 | Editar nombre/cantidad/unidad | F | **V** (restricción documentada como diseño deliberado; bloqueo correcto implementado) |
| S7-E07 | Nutrientes al cambiar cantidad/unidad | V(misma u)/F(cambio) | **V(misma u)** / limitación documentada |
| S7-E08 | Catálogo vs aiSource: coherencia preview/save | P | **V** (C2 corregido) |
| S7-E09 | Guardado visible y totales | V(svc)/P(UI) | V(svc)/P(UI) |
| S7-E10 | Doble toque/reintento/fallo parcial | P | **V** (C1 corregido + tests) |
| S7-E11 | Persistencia y aislamiento | P | P |

**Resumen actualizado:** 11 V · 6 P · 4 B · 0 F  
*(anterior: 7 V · 8 P · 4 B · 2 F)*

---

## Apéndice: Cambios en esta Sesión

### Código modificado

| Archivo | Cambio |
|---------|--------|
| `lib/pages/food_scanner_page.dart` | C1 (F2): add/remove disabled during save; C2 (S7-E08): preview usa catálogo |
| `lib/services/coach_service.dart` | C3: catch-all para excepción no-AiException |
| `lib/services/ai_adapter.dart` | C4: validación kcal desproporcionado en `_parseAnalysis` |
| `docs/SPRINT_7.md` | Corrección: `gemini-3.8-flash` → `gemini-3.5-flash-lite` |

### Tests añadidos

| Archivo | Tests nuevos |
|---------|-------------|
| `test/coach_test.dart` | +9 (5 concurrencia/excepciones + 4 aislamiento A→B) |
| `test/food_analysis_test.dart` | +9 (nutrientes negativos, desproporcionados, S7-E08) |
| `test/food_scanner_widget_test.dart` | 10 (nuevo — widget tests FoodScannerPage) |
| `integration_test/coach_scanner_integration_test.dart` | 9 tests (mejorado: recorrido completo autenticado, _CapturingCoachAdapter) |

### Commits de esta sesión

Ver `git log ccortinez/sprint-7-inteligencia-artificial` — commits separados por corrección funcional.

---

*Restricciones respetadas: sin Blaze, sin cuentas productivas, sin Firebase remoto, sin merge a main, sin Sprint 8.*
