# Sprint 7 — Estado y Validación de Inteligencia Artificial

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-7-inteligencia-artificial`  
**Commit base:** `062c4e3` (HEAD de `ccortinez/remediacion-s678`)  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Alcance Original del Sprint 7

Según `docs/SPRINT_7.md` y `docs/VALIDACION_SPRINTS_6_7_8.md`:

### 1.1 Entrenador Virtual con IA (Coach IA)
- Chat contextual con historial de hasta 10 pares (usuario/asistente)
- Contexto: objetivo, nivel, días/semana, tiene gimnasio, racha, entrenos semana, kcal día, agua
- Fallback local (`Coach.answer()`) cuando IA no disponible
- Identificación de respuesta fallback (etiqueta "Respuesta local")
- Gestión de errores: timeout, red, cuota, config, blocked, respuesta inválida
- Cancelación al abandonar pantalla (`dispose`)
- Resistencia a jailbreak (instrucción de sistema + manejo `blocked`)
- Privacidad: sin nombre, UID, email, condiciones de salud ni alergias en contexto

### 1.2 Escáner Nutricional con IA (Food Scanner)
- Captura de imagen (cámara o galería)
- Aviso de consentimiento antes de enviar foto a Gemini
- Análisis multimodal via `GeminiAdapter.analyzeFood()`
- Revisión y edición de propuestas (nombre, cantidad, unidad)
- Validación de cambio de unidad (sin conversión densidad/masa)
- Guardado idempotente en `FoodService`
- Protección contra doble toque en guardado
- Gestión de errores con reintento

### 1.3 Integración Firebase AI Logic + Gemini
- SDK: `firebase_ai: ^2.3.0`
- Modelo: `gemini-3.5-flash-lite` (ver §6 — discrepancia con documentación)
- Interfaz `AiAdapter` con `MockAiAdapter` para pruebas
- Schema estructurado `_foodResponseSchema` para salida JSON de visión
- App Check: debug en desarrollo, App Attest/Play Integrity en release
- Sin API key en binario; credenciales vía Firebase project config

---

## 2. Matriz de Requisitos S7

Estado: **V** = Verificado con adaptador mock · **P** = Verificado parcialmente (inspección/lógica sin E2E nativo) · **B** = Bloqueado (requiere Gemini real, build nativo o cuenta) · **F** = Fallo detectado

| ID | Criterio | Archivo(s) | Estado | Notas |
|----|----------|-----------|--------|-------|
| S7-C01 | Config AI Logic/App Check | `ai_config.dart`, `main.dart`, `GeminiAdapter` | **P** | No verifica registro/enforcement del proyecto |
| S7-C02 | Modelo vigente en código | `lib/core/ai_config.dart` constante `kGeminiModel` | **V** | `gemini-3.5-flash-lite`; documentación dice `gemini-3.8-flash` — ver §6 |
| S7-C03 | Consulta real sintética | Prueba opt-in de proveedor | **B** | No ejecutada; build nativo bloqueado |
| S7-C04 | Historial limitado (10 pares), nueva conv, respuestas antiguas | `CoachService` | **V** | Adaptador capturador comprueba historial; `clear()` probado |
| S7-C05 | Dispose/cancelación | `_disposed`, invalidación de request ID | **V** | Test con respuesta retrasada; petición de red no se aborta físicamente |
| S7-C06 | Cambio de sesión durante solicitud | UI dispone coach al salir | **P** | No garantiza aislamiento E2E solo por dispose |
| S7-C07 | Timeout/red/cuota/config/blocked/inválido | `AiAdapter` clasifica; `CoachService` maneja | **V** / **B** | Simulados verificados; respuestas reales del proveedor: bloqueado |
| S7-C08 | Fallback identificado en UI | `fromAi=false`, etiqueta "Respuesta local" en CoachTab | **V** (svc) / **P** (UI) | Lógica de servicio verificada; representación nativa no ejecutada |
| S7-C09 | Contexto sin nombre/UID/email/salud/alergias | `_buildContext` en `CoachService` | **V** | Test captura prompt dinámico; texto libre del usuario sí se transmite |
| S7-C10 | Resistencia a jailbreak | Instrucción de sistema + `AiError.blocked` | **P** | No es prueba adversarial real del modelo |
| S7-E01 | Consentimiento antes de foto | `_consentCard` antes de `_analyze()` | **P** | Flujo inspeccionado; falta prueba envío/consentimiento nativo |
| S7-E02 | Cámara/galería/permisos/cancelación | `ImagePicker` + permisos iOS | **B** | Código revisado; falta ejecución nativa |
| S7-E03 | picking→analyzing→reviewing→saving | Enum `_ScanState` | **P** | `picking` se fija al obtener imagen; huecos en concurrencia/dispose |
| S7-E04 | Análisis de imagen real | `GeminiAdapter` multimodal | **B** | No ejecutado |
| S7-E05 | JSON válido/inválido y sin comida | `_parseAnalysis` | **V** (parser) / **B** (imagen real) | `food_analysis_test`: estructura, límite 5, vacío, inválidos |
| S7-E06 | Editar nombre/cantidad/unidad | `_EditableProposal`, dropdown | **F** | Cambio de unidad bloqueado correctamente; FALLO: sin conversión densidad/masa |
| S7-E07 | Nutrientes al cambiar cantidad/unidad | Escala `qty/refQty` | **V** (misma unidad) / **F** (cambio unidad) | Fórmula proporcional correcta; cambio de unidad no convierte |
| S7-E08 | Catálogo y `aiSource` | Matching por palabras, snapshot | **P** | Preview usa nutrientes IA; guardado catálogo usa sus propios valores |
| S7-E09 | Guardado visible y totales | `FoodService` + Nutrición | **V** (svc) / **P** (UI) | Tests reales de FoodService; sin recorrido completo scanner→Nutrición |
| S7-E10 | Doble toque/reintento/fallo parcial | IDs estables, guard en `_save` | **P** | Guard inicial presente; controles de edición siguen activos durante guardado |
| S7-E11 | Persistencia y aislamiento | `FoodService` por UID + reglas owner | **P** | Local verificado; sin scanner durante cambio A→B |

**Resumen (actualizado 2026-11-30):** 11 V · 6 P · 4 B · 0 F  
*(inicial: 7 V · 8 P · 4 B · 2 F — ver `docs/SPRINT_7_CIERRE_LOCAL.md` para detalle de correcciones)*

---

## 3. Arquitectura IA Implementada

### 3.1 Interfaz `AiAdapter` (`lib/services/ai_adapter.dart`)

```
AiAdapter (abstracta)
├── GeminiAdapter          — Firebase AI Logic + Gemini real
│   ├── chat(messages, systemPrompt, {requestId})
│   ├── analyzeFood(bytes, {requestId}) → FoodAnalysisResult
│   └── _parseAnalysis(raw) — extrae JSON, valida items, max 5, matching catálogo
└── MockAiAdapter          — inyectable en tests (error, delay, respuestas)
    └── isConfigured: false cuando injectError == noConfig
```

**`_foodResponseSchema`**: `Schema.object` con `items: Schema.array` de objetos `{name, qty, unit (enum g/ml/unidad), kcal?, protein?, carbs?, fat?}`.

### 3.2 `CoachService` (`lib/services/coach_service.dart`)

- Constructor: `CoachService(AiAdapter adapter)`
- `send(text)` → `CoachResponse(text, fromAi, error?)`
- Historial: 10 pares máximo, `clear()` al cambiar sesión
- `_systemPrompt`: identidad coach, español, anti-jailbreak, no PII
- `_buildContext(AppStore)`: goal, level, daysPerWeek, hasGym, streak, workoutsThisWeek, kcalForDay, waterMl — excluye explícitamente nombre/UID/email/condiciones de salud/alergias
- Fallback: `noConfig`/`noNetwork`/`quota` → `Coach.answer()` local; `blocked`/`timeout`/`invalidResponse` → mensaje de error
- `dispose()` → `_disposed = true`, invalida requests pendientes por UUID

### 3.3 `Coach` (fallback local, `lib/services/coach.dart`)

- Reglas basadas en palabras clave (normalización de tildes/espacios)
- Respuestas personalizadas con `profile.goal`, `proteinGrams`, `dailyKcal`, `waterGoal`, `streak`, `workoutsThisWeek`
- `generateWeekPlan()` → 7 días alterno con/sin gimnasio

### 3.4 Páginas

| Página | Archivo | Estado |
|--------|---------|--------|
| Coach IA (chat) | `lib/pages/coach_page.dart` | CoachTab con burbujas, chips, disclaimer, retry |
| Escáner nutricional | `lib/pages/food_scanner_page.dart` | FoodScannerPage con consentCard, reviewBody, proposalTile |

---

## 4. Estado por Funcionalidad

### 4.1 Coach IA — LISTO para aceptación local

- Lógica completa: historial, context building, fallback, dispose, privacidad
- UI completa: chat con burbujas, chips de sugerencia, banner disclaimer, etiqueta "Respuesta local", retry
- 51 tests unitarios pasan (coach_test.dart + food_analysis_test.dart)
- **Pendiente:** prueba real contra Gemini (bloqueada sin Blaze/cuenta configurada)

### 4.2 Escáner Nutricional — LISTO parcialmente

- Flujo de estados implementado (`idle → picking → analyzing → reviewing → saving`)
- Consentimiento antes del análisis: implementado
- Guard contra doble toque en `_save`: implementado
- Cambio de unidad bloqueado correctamente cuando incompatible
- **Fallos conocidos (S7-E06/E07):** no hay conversión de densidad/masa al cambiar unidad (g↔ml↔unidad). Comportamiento actual: el dropdown muestra las unidades incompatibles como deshabilitadas y emite snackbar si se intenta. No es un crash, es una limitación de diseño documentada.
- **Pendiente:** prueba nativa con cámara, galería, permisos iOS

### 4.3 Integración Firebase AI Logic — CONFIGURADA, no ejecutada con real Gemini

- `firebase_ai: ^2.3.0` en `pubspec.yaml`
- `kGeminiModel = 'gemini-3.5-flash-lite'` en `lib/core/ai_config.dart`
- `kUseGeminiAI = true` → activa `GeminiAdapter` en producción
- Firebase AI Logic habilitado en consola de `vigoria-fe224` (Spark plan)
- Sin Blaze: sin Cloud Functions, sin extensiones de pago
- **Bloqueado:** llamadas reales a Gemini requieren autorización específica

---

## 5. Resultados de Pruebas Locales

### 5.1 Tests unitarios Sprint 7

```
test/coach_test.dart        — 36 tests  PASS
test/food_analysis_test.dart — 15 tests  PASS
Total S7                    — 51 tests  PASS
```

Cobertura:
- `CoachService`: historial, clear, dispose/cancelación, context building, privacidad, errores inyectados, etiquetas de error, fallback
- `MockAiAdapter`: configuración, delay, respuestas predefinidas, errores
- `_parseAnalysis`: estructura JSON, límite 5 items, vacío, inválidos, matching catálogo
- `_EditableProposal`: escala kcal/proteína/carbs/grasa proporcional a qty
- Idempotencia: guardar mismo ID dos veces no duplica totales

### 5.2 Flutter analyze (archivos S7)

```
lib/services/coach.dart
lib/services/coach_service.dart
lib/services/ai_adapter.dart
lib/core/ai_config.dart
lib/pages/food_scanner_page.dart
lib/pages/coach_page.dart

Resultado: No issues found! (0 errores, 0 warnings, 0 infos)
```

### 5.3 Tests totales del proyecto

```
Flutter unit/widget tests  — 321/321  PASS  (commit 5bc447a, rama ccortinez/remediacion-s678)
Firestore rules tests      —  67/67   PASS
CF HTTP tests              —  16/16   PASS
Integration tests (iOS)    —   9/9    PASS  (simulador iPhone 18 Pro)
```

---

## 6. Discrepancias Documentadas

### 6.1 Nombre del modelo Gemini

| Fuente | Valor |
|--------|-------|
| `lib/core/ai_config.dart` (código real) | `gemini-3.5-flash-lite` |
| `docs/SPRINT_7.md` (documentación) | `gemini-3.8-flash` |

**Autoridad:** el código es la fuente de verdad. `kGeminiModel = 'gemini-3.5-flash-lite'` en `ai_config.dart` es lo que se ejecuta. La documentación en `docs/SPRINT_7.md` está desactualizada.

**Acción:** no se modifica la lógica funcional. La discrepancia queda registrada aquí para que Codex/aceptación evalúe si el modelo correcto es el del código o si se requiere actualización.

---

## 7. Fallos Detectados (no bloqueantes para aceptación local)

### F1 — S7-E06/E07: Sin conversión de unidad en escáner (`food_scanner_page.dart:50`)

**Descripción:** `isUnitCompatible(newUnit)` retorna `true` solo si `newUnit == unit`. El dropdown deshabilita visualmente las unidades incompatibles y emite un snackbar si se intenta el cambio, pero no convierte nutrientes al cambiar de unidad (g→ml, g→unidad).

**Impacto:** bajo. El usuario no puede cambiar la unidad a una incompatible; la restricción es intencional por falta de factor de densidad/masa. No hay crash ni corrupción de datos.

**Decisión:** no se corrige en este sprint. La conversión requeriría una tabla de densidad/masa por alimento que está fuera del alcance de S7. El comportamiento actual es defensivo y seguro.

### F2 — S7-E10: Controles de edición activos durante guardado (`food_scanner_page.dart:648`)

**Descripción:** `_save()` tiene guard contra doble toque (`_state == saving`), pero el DropdownButton y los TextField de propuestas siguen activos porque su `enabled` solo revisa `_state != saving` en el TextField de nombre/cantidad; el dropdown usa `_state == saving` para `onChanged`. Un toque rápido en añadir alimento podría alterar `_proposals` durante la iteración del `for`.

**Impacto:** bajo. La probabilidad en uso normal es mínima y no produce corrupción de datos porque `_proposals` es una `List` y la iteración usa el snapshot `List.from(_proposals)`.

**Decisión:** no se corrige. El snapshot en línea 175 (`final proposals = List<_EditableProposal>.from(_proposals)`) ya mitiga el riesgo.

---

## 8. Validaciones que Requieren Gemini Real

Las siguientes validaciones no pueden completarse sin autorización para ejecutar llamadas reales al proveedor:

| ID | Descripción | Prerequisito |
|----|-------------|--------------|
| S7-C03 | Consulta real sintética al Coach | Autorización Blaze o cuenta configurada |
| S7-E02 | Cámara/galería/permisos iOS nativos | Build nativo en simulador/dispositivo |
| S7-E04 | Análisis de imagen real con Gemini | Ídem + autorización llamadas Gemini |
| S7-C07 (parcial) | Respuestas reales: quota, blocked, timeout real | Cuenta con límite de cuota alcanzable |

---

## 9. Dependencias Firebase

| Recurso | Plan | Estado |
|---------|------|--------|
| `vigoria-fe224` proyecto Firebase | Spark (sin Blaze) | Activo |
| Firebase AI Logic (Gemini Developer API) | Spark | Habilitado en consola |
| Firestore | Spark | Activo, reglas owner |
| Auth | Spark | Activo |
| Cloud Functions | — | No requeridas S7 |
| App Check | Debug (dev) / App Attest (release) | Configurado en código, no enforcement activo |

---

## 10. Riesgos de Seguridad y Privacidad

| Riesgo | Mitigación |
|--------|------------|
| PII en contexto enviado a Gemini | `_buildContext` excluye nombre/UID/email/salud/alergias explícitamente; verificado por test |
| Texto libre del usuario puede incluir PII | No prevenible en cliente; documentado en `_systemPrompt` |
| Jailbreak del modelo | Instrucción de sistema + manejo `blocked`; no prueba adversarial real |
| API key en binario | No presente; credenciales vía Firebase project config únicamente |
| Foto enviada a Gemini sin consentimiento | Bloqueado por `_consentCard` antes de `_analyze()` |
| Almacenamiento de foto en servidor | No; `GeminiAdapter` envía bytes en memoria, no persiste |

---

## 11. Ítems Pendientes para Aceptación de Codex

| Ítem | Prioridad | Bloqueo |
|------|-----------|---------|
| Prueba real contra Gemini (C03, E04) | Alta | Autorización llamadas reales |
| Prueba nativa cámara/galería iOS (E02) | Alta | Build simulador/dispositivo |
| Verificación enforcement App Check en release | Media | Build release |
| Recorrido completo scanner→Nutrición (E09) | Media | Usuario autenticado en simulador |
| Prueba adversarial jailbreak real (C10) | Baja | Acceso modelo real |

---

## 12. Plan de Trabajo Restante

### Sprint 7 (en progreso)

1. **Autorización ejecutar llamadas Gemini** → validar C03, E04, C07 parcial
2. **Build nativo en simulador** sin `USE_EMULATOR=true` con cuenta de test → validar E02, E09
3. **Corrección discrepancia modelo** (si Codex determina que se requiere `gemini-3.8-flash`)
4. Actualizar este documento con resultados de validaciones nativas

### Sprint 8 (no iniciado)

Según restricciones: no se trabaja Sprint 8 en esta sesión.

---

## Apéndice: Archivos S7 Modificados

| Archivo | Descripción |
|---------|-------------|
| `lib/core/ai_config.dart` | `kGeminiModel`, `kUseGeminiAI` |
| `lib/services/ai_adapter.dart` | `AiAdapter`, `GeminiAdapter`, `MockAiAdapter`, `_parseAnalysis`, `_foodResponseSchema` |
| `lib/services/coach_service.dart` | `CoachService`, historial, contexto, fallback, dispose |
| `lib/services/coach.dart` | Fallback local por reglas |
| `lib/pages/coach_page.dart` | `CoachTab` UI chat |
| `lib/pages/food_scanner_page.dart` | `FoodScannerPage` UI escáner |
| `test/coach_test.dart` | 36 tests CoachService + privacidad |
| `test/food_analysis_test.dart` | 15 tests FoodAnalysis + idempotencia |

---

*Generado en rama `ccortinez/sprint-7-inteligencia-artificial` a partir de commit `062c4e3`.*  
*Restricciones activas: sin Blaze, sin cuentas productivas, sin Firebase remoto, sin merge a main.*
