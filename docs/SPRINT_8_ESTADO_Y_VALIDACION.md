# Sprint 8 — Estado y Validación Local

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-8-seguridad-entrenadores`  
**Base:** `ccortinez/sprint-7-inteligencia-artificial` @ `622344f`  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Alcance Original del Sprint 8

| Área | Funcionalidades |
|------|----------------|
| Gestión de cuentas | Eliminación completa de cuenta (email + Google), reautenticación, limpieza de datos |
| Seguridad de datos | Prevención de recreación post-eliminación (`deletionLocks`, `notDeleting`) |
| Roles de entrenador | Custom claims Firebase Auth, no email |
| Gestión de grupos | Ciclo de vida, archivado al eliminar entrenador, índice de membresías |
| Asignaciones | `createAssignment` CF con validación R3 completa (todos los índices 0-29) |
| Adherencia | Días únicos de entrenamiento (no sesiones), tope 100% |
| Snapshot de rutina | `workoutFromSnapshot` preserva snapshot en lugar de catálogo actual |
| Bug fixes | Firebase Android, `startAt` conserva fecha futura, `aiSource` en reglas, adherencia, validación imperial de peso (H18) |
| Piloto | ≥15 participantes (bloqueado hasta deployment) |

---

## 2. Inventario de Implementaciones Existentes

### 2.1 Cloud Functions (`functions/src/index.ts`)

| Función | Tipo | Estado |
|---------|------|--------|
| `deleteUserAccount` | HTTPS callable | Implementada — 8 fases idempotentes, `auth_time` check (<5min), `deletionLocks` |
| `createAssignment` | HTTPS callable | Implementada — R3 completo (índices 0-29), autorización por claim, grupo archivado |
| `validateAssignment` | Firestore trigger | Implementada — capa defensiva para Admin SDK externo |
| `onUserDeleted` | Auth trigger | Implementada — limpieza residual cuando Auth elimina fuera del flujo normal |

### 2.2 Firestore Rules (`firestore.rules`)

| Colección | Protección | Estado |
|-----------|-----------|--------|
| `users/{uid}` | `notDeleting(uid)`, `validBasic()` | Implementada |
| `users/{uid}/private` | Solo propietario, solo `health_profile` | Implementada |
| `users/{uid}/food_records` | `notDeleting`, `validFoodRecord` (con `aiSource` max 64 chars) | Implementada |
| `users/{uid}/water_records` | `notDeleting`, `validWaterRecord` | Implementada |
| `users/{uid}/weight_history` | `notDeleting`, rango 20-500 kg | Implementada |
| `users/{uid}/workout_sessions` | `notDeleting`, `validSession`, inmutable | Implementada |
| `groups/{gid}` | Solo trainer con claim, `validGroup` | Implementada |
| `groups/{gid}/members/{uid}` | Invite válido, grupo no archivado | Implementada |
| `groups/{gid}/assignments/{aid}` | `allow create: if false` (solo vía CF), update solo status | Implementada |
| `groups/{gid}/completions/{sid}` | Miembro del grupo, userId==auth.uid | Implementada |
| `groupInvites/{code}` | Solo lectura pública, create solo trainer | Implementada |
| `deletionLocks/{uid}` | `allow read, write: if false` (solo Admin SDK) | Implementada |
| `userGroupMemberships/{uid}` | Solo propietario, lista de groupIds | Implementada |

### 2.3 Cliente Flutter

| Componente | Estado |
|-----------|--------|
| `AppStore.deleteAccount()` | Implementado — drena cola, `_deletionStarted=true`, CF call, clearAll |
| `AppStore.isValidWeightKg(kg)` | Estático — valida 20≤kg≤500 (mismo contrato que Firestore Rules) |
| `SettingsPage._deleteAccountFlow` | Implementado — reauth email/Google, diálogo confirmación |
| `progress_page.dart._submit()` | **Corregido (H18)** — valida kg canónico, no valor de display |
| `firebase_profile_repository.dart` | Corregido (H16) — rol desde claim, no email |
| `TrainerService` | Implementado — CRUD grupos, asignaciones vía CF, adherencia |
| `GroupMember.recordCompletion` | Corregido (Bug 4) — días únicos con `Set<String>` |
| `Assignment.workoutFromSnapshot` | Corregido (Bug 5) — usa snapshot, no catálogo |
| `scripts/admin_trainer_role.js` | Implementado — asignación de custom claim trainer |

---

## 3. Matriz de Requisitos

Estados: **V** = Verificado con test real, **P** = Parcialmente verificado, **B** = Bloqueado por infraestructura, **F** = Defecto reproducido, **C** = Corregido este sprint

### 3.1 Gestión de cuenta y eliminación

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-D01 | Cancelación/contraseña vacía/reauth fallida | `SettingsPage._deleteAccountFlow` | `account_deletion_test.dart` (3), `account_deletion_widget_test.dart` (7), `security_s8_test.dart` S8-D01 (4) | **V** lógica; **P** SettingsPage sin mock Auth real |
| S8-D02 | Email/password y Google | Ramas en `_deleteAccountFlow` | `account_deletion_widget_test.dart` | **P** lógica; **B** GoogleAuthProvider real |
| S8-D03 | Borrado real en Auth/Firestore | `deleteUserAccount` CF | `emulator_offline_test.dart` "borrado real" (401 docs) + `security_s8_integration_test.dart` H14-A | **V** contra emulador |
| S8-D04 | >400 documentos por colección | Batches de 400 en `deleteSubcollection` | `cf_delete.test.cjs` fixture 401 docs + `emulator_offline_test.dart` | **V** contra emulador |
| S8-D05 | Perfil privado/raíz/Auth | Fases user_doc + auth de la CF | `emulator_offline_test.dart` + `cf_delete.test.cjs` | **V** contra emulador |
| S8-D06 | Caché/listeners/escrituras pendientes | `_deletionStarted`, `await _saveQueue` | `security_s8_integration_test.dart` H14-A + `security_s8_test.dart` H14 | **V** guard real + integración |
| S8-D07 | Memberships/completions/grupos/invitaciones | Fases memberships, completions, trainer_groups, invites | `emulator_offline_test.dart` + `cf_delete.test.cjs` | **V** contra emulador |
| S8-D08 | Fallos parciales y reintento | Fases idempotentes, `deletionPhase` persistido | `cf_delete.test.cjs` idempotencia | **V** contra emulador |
| S8-D09 | Grupos del entrenador y terceros | Archivado (no eliminación), política documentada | `cf_delete.test.cjs` historial terceros + `emulator_offline_test.dart` | **V** contra emulador |

### 3.2 Roles y autorización

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-R01 | Rol solo por claim (no email) | `firebase_profile_repository.dart:79` claim check | `security_s8_integration_test.dart` H16-A + H16-B + `security_s8_test.dart` H16 (4 tests) | **V** real (FirebaseProfileRepository contra emulador) |
| S8-R02 | Usuario normal no puede crear grupos | `allow create: if trainer()` en rules | `access.test.cjs` | **V** contra emulador Firestore |
| S8-R03 | Entrenador solo gestiona sus grupos | `groupOwner(gid)` en rules + CF check | `cf_http.test.cjs` (grupo ajeno) + `access.test.cjs` | **V** contra emuladores |
| S8-R04 | CF verifica claim en cada llamada | `request.auth.token.trainer` en createAssignment | `cf_http.test.cjs` (alumno sin claim) | **V** contra emuladores |
| S8-R05 | Rol revocado: CF rechaza (no confía en cliente) | Verificación server-side en cada CF call | Pendiente test específico | **P** documentado; **B** token con claim expirado |

### 3.3 Asignaciones

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-A01 | createAssignment valida todos los ejercicios (R3) | `isValidExerciseElement` índices 0-29 | `cf_http.test.cjs` índices 5 y 29 + `access.test.cjs` R3 | **V** contra emuladores |
| S8-A02 | Creación directa desde Firestore bloqueada | `allow create: if false` en rules | `security_s8_integration_test.dart` S8-A01 + `access.test.cjs` | **V** real (Firestore Rules + Dart cliente) |
| S8-A03 | startAt futuro permitido | `Timestamp.fromDate(startAt)` en CF | `security_s8_test.dart` S8-O02 (7 tests) | **V** modelo |
| S8-A04 | Update bloqueado excepto campo status | `allow update: if groupOwner && affectedKeys.hasOnly(['status'])` | `security_s8_integration_test.dart` S8-A02 + `access.test.cjs` | **V** bypass bloqueado |
| S8-A05 | Grupo archivado rechaza nuevas asignaciones | `if (group.archived)` en createAssignment | `cf_http.test.cjs` (1 test) | **V** contra emuladores |

### 3.4 Grupos, adherencia y snapshot

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-G01 | Grupo archivado bloquea nuevos miembros | `!get(group).archived` en members rule | `access.test.cjs` | **V** contra emulador |
| S8-O03 | workoutFromSnapshot usa snapshot invariante | `Assignment.workoutFromSnapshot` | `security_s8_test.dart` S8-O03 (4 tests) | **V** |
| S8-O04 | Adherencia por días únicos, tope 100% | `GroupMember.recordCompletion`, `Set<String>` | `security_s8_test.dart` S8-O04 (5 tests) + `account_deletion_test.dart` (5 tests) | **V** |
| S8-O05 | Índice de membresías `userGroupMemberships/{uid}` | Cliente al unirse; CF al eliminar | `cf_delete.test.cjs` + `emulator_offline_test.dart` membresía histórica | **V** contra emulador |

---

## 4. Hallazgos — Estado Final S8

| Hallazgo | Descripción | Estado final |
|----------|------------|--------------|
| H13 | Eliminación deja referencias (completions, grupos, memberships) | **V** — CF cubre completions via collectionGroup, memberships via índice, grupos archivados. Test: `cf_delete.test.cjs` + `emulator_offline_test.dart` + `security_s8_integration_test.dart` H14-A. |
| H14 | Escrituras no drenadas antes del borrado | **V** — `_deletionStarted=true`, `await _saveQueue.catchError`. Test real: `security_s8_integration_test.dart` H14-A (deleteAccount drena escrituras, weight_history vacío post-delete). |
| H15 | aiSource sin validación de tipo/tamaño | **V** — Regla: `text(d.aiSource, 64)`. Test: `access.test.cjs` H15. |
| H16 | Rol visual por email, no por claim | **V** — Corregido: `token.claims?['trainer'] == true`. Test real: `security_s8_integration_test.dart` H16-A (email "trainer" sin claim → trainer=false con repo real). |
| H18 | Límites de peso discrepantes | **C** — **Corregido en `progress_page.dart`**: `_submit()` ahora valida kg canónico via `AppStore.isValidWeightKg(kg)` en lugar del valor de display. Test: `security_s8_test.dart` H18 (6 tests) + `security_s8_integration_test.dart` H18-D. |

---

## 5. Resultados de Regresión — Todos ejecutados en esta sesión (commit definitivo)

### 5.1 Flutter unit/widget tests

```
Flutter unit/widget tests    — 390/390  PASS  (2026-11-30)
  Línea base S7:        349/349
  Nuevos S8 anteriores:  +35 (security_s8_test)
  Nuevos H18 fix:         +6 (security_s8_test)
  Total:                390/390
```

### 5.2 Flutter analyze

```
5 warnings — TODOS PRE-EXISTENTES en test/codex_d2_session_race_test.dart
  (subtype_of_sealed_class ×5 — sealed Firestore classes en test de D2 Sprint 6)
0 errores nuevos | 0 warnings nuevos
```

### 5.3 Firestore Rules tests (emulador activo)

```
test/firestore/access.test.cjs       — 38/38  PASS  (2026-11-30)
test/firestore/workout_sessions.test.cjs — 29/29  PASS  (2026-11-30)
```

### 5.4 Cloud Functions tests (emulador activo)

```
test/cf_http.test.cjs    — 10/10  PASS  (2026-11-30)
test/cf_delete.test.cjs  —  6/6   PASS  (2026-11-30)
```

### 5.5 Integration tests S6 (simulador + emulador activo)

```
integration_test/emulator_offline_test.dart  — 9/9  PASS  (2026-11-30)
  Simulador: iPhone 18 Pro (497AFAF8)
```

### 5.6 Integration tests S7 (simulador + emulador activo)

```
integration_test/coach_scanner_integration_test.dart  — 9/9  PASS  (2026-11-30)
  Simulador: iPhone 18 Pro (497AFAF8)
```

### 5.7 Integration tests S8 — NUEVOS en este commit

```
integration_test/security_s8_integration_test.dart  — 9/9  PASS  (2026-11-30)
  Simulador: iPhone 18 Pro (497AFAF8)
```

**Tests en este archivo:**
| Grupo | Test | Verificación real |
|-------|------|------------------|
| H16 | email "trainer" sin claim → trainer=false | FirebaseProfileRepository.loadOrCreate contra emulador Auth |
| H16 | email normal sin claim → trainer=false | FirebaseProfileRepository.loadOrCreate contra emulador Auth |
| H18-A | kg 20-500 → válido | AppStore.isValidWeightKg (método estático) |
| H18-B | 20 lb → 9.07 kg → inválido | AppStore.isValidWeightKg |
| H18-C | 45 lb → 20.41 kg → válido | AppStore.isValidWeightKg |
| H18-D | addWeight(9.07) lanza ArgumentError | AppStore real contra emulador |
| H14-A | deleteAccount drena escrituras → weight_history vacío | AppStore.deleteAccount() + CF contra emulador |
| S8-A01 | create directo de assignment → permission-denied | Firestore Rules contra emulador |
| S8-A02 | update exercisesSnapshot → permission-denied | Firestore Rules contra emulador |

---

## 6. Defectos Encontrados y Corregidos en Esta Sesión

### H18 — Validación imperial de peso (CORREGIDO)

**Archivo:** `lib/pages/progress_page.dart`

**Defecto:** `_LogWeightSheetState._submit()` y `_EditWeightSheetState._submit()` validaban el valor de display (`v < 20 || v > 350`) sin convertir a kg canónico. En modo imperial, un usuario que ingresaba 20–44 lb:
1. Pasaba la validación UI (20 ≥ 20 en lb → apariencia de valor válido)
2. Recibía el error genérico "No se pudo guardar el peso" cuando `addWeight()` lanzaba `ArgumentError`

**Ruta de fallo reproducida:**
- Imperial: ingresar 20 lb → `v=20.0` pasa `v < 20` → `kg = 20/2.20462 = 9.07` → `addWeight(9.07)` lanza `ArgumentError` → UI muestra SnackBar genérico sin explicación

**Corrección:**
```dart
// ANTES:
if (v == null || v < 20 || v > 350) { ... }
final kg = widget.imperial ? v / 2.20462 : v;

// DESPUÉS:
if (v == null) { ... }
final kg = widget.imperial ? v / 2.20462 : v;
if (!AppStore.isValidWeightKg(kg)) { ... } // valida kg canónico
```

**Tests:** 6 tests nuevos en `test/security_s8_test.dart` grupo "H18" + `security_s8_integration_test.dart` H18-D.

---

## 7. Arquitectura de Seguridad (sin cambios)

### 7.1 Capas de protección

```
Cliente Flutter
  └── reautenticación reciente (<5 min vía auth_time server-side)
  └── _deletionStarted: bloquea escrituras locales antes de CF call
  └── _saveQueue drenada antes de CF call
  └── progress_page._submit(): valida kg canónico (20-500) — fix H18

Cloud Function (Admin SDK — omite Firestore Rules)
  └── Verifica request.auth (autenticado)
  └── Verifica auth_time (<5 min)
  └── Escribe deletionLock ANTES de modificar datos
  └── 8 fases idempotentes con estado persistido en Firestore
  └── Elimina en orden: subcollections → completions → memberships → trainer_groups → invites → user_doc → auth

Firestore Rules
  └── notDeleting(uid): bloquea escrituras si deletionLock existe O deletionInProgress=true
  └── allow create: if false en assignments (solo CF puede crear)
  └── trainer() verifica claim, no email
  └── validFoodRecord, validWaterRecord, validSession, validHealth
  └── weight_history: 20 ≤ kg ≤ 500 (coincide con AppStore.isValidWeightKg)
```

---

## 8. Pendientes Específicos para Codex

| # | Ítem | Prioridad | Tipo |
|---|------|-----------|------|
| 1 | Desplegar Firestore Rules (`firebase deploy --only firestore:rules`) | Alta | Infraestructura |
| 2 | Desplegar Cloud Functions | Alta | Infraestructura (requiere Blaze) |
| 3 | Asignar claim trainer a usuarios del piloto via `scripts/admin_trainer_role.js` | Media | Configuración |
| 4 | Validar recorrido E2E de eliminación de cuenta en simulador/dispositivo real | Media | QA |
| 5 | Build iOS para TestFlight / APK Android | Media | Build |
| 6 | Piloto ≥15 participantes y métricas | Alta | Negocio |
| 7 | Test H16 con token real que lleva claim=true (requiere custom token del emulador) | Baja | Test |
| 8 | Test H18 en modo imperial en dispositivo real | Baja | QA |

---

*Restricciones respetadas: sin Blaze, sin Firebase remoto, sin merge a main, sin Sprint 9.*
