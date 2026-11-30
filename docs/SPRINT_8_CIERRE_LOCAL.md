# Sprint 8 — Cierre de Validación Local

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-8-seguridad-entrenadores`  
**Base:** `622344f` (Sprint 7)  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Resumen Ejecutivo

Sprint 8 completamente desarrollado y validado localmente con emuladores activos. Se corrigió el defecto H18, se crearon tests de integración reales (no simulados) para H13, H14, H16 y los controles de acceso de asignaciones, y se ejecutaron todas las suites existentes confirmando regresión cero.

| Categoría | Resultado |
|-----------|-----------|
| Flutter unit/widget tests | **390/390 PASS** (+6 nuevos de H18) |
| Firestore Rules tests | **67/67 PASS** (38 access + 29 workout_sessions) |
| Cloud Functions HTTP tests | **10/10 PASS** |
| Cloud Functions delete tests | **6/6 PASS** |
| Integration tests S6 | **9/9 PASS** (regresión limpia) |
| Integration tests S7 | **9/9 PASS** (regresión limpia) |
| Integration tests S8 (nuevos) | **9/9 PASS** (H16, H18, H14, S8-A) |
| flutter analyze | 5 warnings pre-existentes, 0 errores nuevos |
| H18 defecto corregido | ✅ `progress_page.dart` validación canónica |

---

## 2. Inventario de Avances Preservados

| Componente | Implementación | Estado |
|-----------|---------------|--------|
| `deleteUserAccount` CF | 8 fases idempotentes, deletionLocks, auth_time <5min | ✅ Preservado |
| `createAssignment` CF | R3 completo (índices 0-29), claim check | ✅ Preservado |
| `validateAssignment` trigger | Capa defensiva post-create | ✅ Preservado |
| `onUserDeleted` trigger | Limpieza residual | ✅ Preservado |
| Firestore Rules completo | 289 líneas, todas las colecciones S8 | ✅ Preservado |
| `AppStore.deleteAccount()` | Drenar cola, CF call, clearAll | ✅ Preservado |
| `SettingsPage._deleteAccountFlow` | Email + Google, reauth | ✅ Preservado |
| Rol desde claim (H16 corregido) | `firebase_profile_repository.dart` | ✅ Preservado |
| `GroupMember.recordCompletion` | Días únicos con Set<String> | ✅ Preservado |
| `Assignment.workoutFromSnapshot` | Snapshot invariante | ✅ Preservado |
| `progress_page._submit()` | **CORREGIDO H18**: validación canónica de kg | ✅ Corregido |
| Bug Android Firebase options | `firebase_options.dart` | ✅ Preservado |

---

## 3. Defecto Corregido en Esta Sesión

### H18 — Validación imperial de peso

**Archivo:** `lib/pages/progress_page.dart`

**Ruta de fallo**: usuario imperial ingresa 20 lb → pasa validación UI (20 ≥ 20) → 9.07 kg canónico → `addWeight()` lanza `ArgumentError` → SnackBar genérico sin explicación.

**Corrección**: `_submit()` ahora valida el kg canónico con `AppStore.isValidWeightKg(kg)` antes de hacer `pop()`. Esto hace que el mensaje de validación aparezca en el diálogo (no en un SnackBar confuso) y mantiene el contrato de las Firestore Rules (20–500 kg).

---

## 4. Nuevas Pruebas en Esta Sesión

### 4.1 Unit tests añadidos a `test/security_s8_test.dart`

| Grupo | Tests nuevos | Qué acreditan |
|-------|-------------|---------------|
| H18: AppStore.isValidWeightKg | +6 | Contrato 20-500 kg, casos imperial, límites |

### 4.2 Integration tests nuevos: `integration_test/security_s8_integration_test.dart`

| Grupo | Tests | Verificación real |
|-------|-------|------------------|
| H16: FirebaseProfileRepository | 2 | Repo real contra emulador Auth — email "trainer" sin claim ≠ entrenador |
| H18: AppStore.isValidWeightKg | 4 | isValidWeightKg estático + addWeight(9.07) lanza ArgumentError |
| H14: AppStore — escrituras bloqueadas | 1 | deleteAccount() drena escrituras; weight_history vacío post-delete |
| S8-A: Assignment — escritura directa | 2 | Firestore Rules bloquea create + update directo |

---

## 5. Regresión Completa

### 5.1 Unit/widget tests

```
Flutter unit/widget tests    — 390/390  PASS  (2026-11-30)
  Línea base S7:        349/349
  Nuevos S8 anteriores:  +35 (security_s8_test)
  Nuevos H18:             +6 (security_s8_test)
  Total:                390/390
```

### 5.2 Firestore Rules (emuladores activos)

```
test/firestore/access.test.cjs           — 38/38  PASS
test/firestore/workout_sessions.test.cjs — 29/29  PASS
```

### 5.3 Cloud Functions (emuladores activos)

```
test/cf_http.test.cjs    — 10/10  PASS
test/cf_delete.test.cjs  —  6/6   PASS
```

### 5.4 Integration tests S6 + S7 (simulador iPhone 18 Pro + emuladores)

```
integration_test/emulator_offline_test.dart         — 9/9  PASS
integration_test/coach_scanner_integration_test.dart — 9/9  PASS
```

### 5.5 Integration tests S8 (simulador iPhone 18 Pro + emuladores)

```
integration_test/security_s8_integration_test.dart  — 9/9  PASS
```

---

## 6. Diferenciación: Implementado vs Validado

| Componente | Implementado | Test unitario | Test integración real | Validado UI | Pendiente dispositivo | Pendiente producción |
|-----------|:---:|:---:|:---:|:---:|:---:|:---:|
| `deleteUserAccount` CF | ✅ | ✅ simulado | ✅ emulador | ❌ | ❌ | ❌ |
| Firestore Rules | ✅ | — | ✅ 67/67 emulador | — | — | ❌ |
| `createAssignment` CF | ✅ | ✅ simulado | ✅ emulador | ❌ | ❌ | ❌ |
| Rol desde claim (H16) | ✅ | ✅ | ✅ repo real emulador | ❌ | ❌ | ❌ |
| Adherencia días únicos | ✅ | ✅ | ✅ indirecto (S6) | ❌ | ❌ | ❌ |
| workoutFromSnapshot | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| Assignment.isEffective | ✅ | ✅ | — | ❌ | ❌ | ❌ |
| Assignment write bloqueado | ✅ | ✅ | ✅ Dart + rules emulador | ❌ | ❌ | ❌ |
| SettingsPage delete flow | ✅ | ✅ lógica | ✅ S6 + H14-A | ❌ real | ❌ | ❌ |
| H18 fix progress_page | ✅ | ✅ 6 tests | ✅ H18-D addWeight | ❌ | ❌ | ❌ |
| deletionLocks guard | ✅ | ✅ | ✅ cf_delete + H14-A | ❌ | ❌ | ❌ |
| Piloto ≥15 | ❌ | — | — | — | — | ❌ |

---

## 7. Hallazgos Abiertos (Pendientes Codex/Infraestructura)

| Hallazgo | Descripción | Acción Requerida |
|----------|------------|-----------------|
| S8-R05 | Rol revocado: CF rechaza (token con claim expirado) | Test con custom token real del emulador |
| S8-D03 E2E | Recorrido real de eliminación en dispositivo | Build + dispositivo físico |
| S8-E01 | Build distribución iOS/Android | Android SDK + cuenta Apple |
| S8-E03 | Piloto ≥15 participantes | Despliegue productivo |

---

## 8. Commits de Esta Sesión

| Commit | Contenido |
|--------|-----------|
| `62a8f5b` | Baseline S8: 35 tests, documentación inicial |
| _(pendiente)_ | H18 fix + 6 tests + integration tests S8 (9 tests) + docs actualizados |

---

*Restricciones respetadas: sin Blaze, sin cuentas productivas, sin Firebase remoto, sin merge a main, sin Sprint 9.*
