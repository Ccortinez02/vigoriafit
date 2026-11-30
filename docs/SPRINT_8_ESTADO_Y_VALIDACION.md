# Sprint 8 — Estado y Validación Local

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-8-seguridad-entrenadores`  
**Base:** `ccortinez/sprint-7-inteligencia-artificial` @ `622344f`  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Alcance Original del Sprint 8

Según `docs/SPRINT_8.md` y documentación de proyecto de título:

| Área | Funcionalidades |
|------|----------------|
| Gestión de cuentas | Eliminación completa de cuenta (email + Google), reautenticación, limpieza de datos |
| Seguridad de datos | Prevención de recreación post-eliminación (`deletionLocks`, `notDeleting`) |
| Roles de entrenador | Custom claims Firebase Auth, no email |
| Gestión de grupos | Ciclo de vida, archivado al eliminar entrenador, índice de membresías |
| Asignaciones | `createAssignment` CF con validación R3 completa (todos los índices 0-29) |
| Adherencia | Días únicos de entrenamiento (no sesiones), tope 100% |
| Snapshot de rutina | `workoutFromSnapshot` preserva snapshot en lugar de catálogo actual |
| Bug fixes | Firebase Android, `startAt` conserva fecha futura, `aiSource` en reglas, adherencia |
| Piloto | ≥15 participantes (bloqueado hasta deployment) |

**No están en alcance:** Sprint 6/7, nuevas pantallas, cambios de modelo de datos no relacionados.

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
| `SettingsPage._deleteAccountFlow` | Implementado — reauth email/Google, diálogo confirmación |
| `firebase_profile_repository.dart` | Corregido (H16) — rol desde claim, no email |
| `TrainerService` | Implementado — CRUD grupos, asignaciones vía CF, adherencia |
| `GroupMember.recordCompletion` | Corregido (Bug 4) — días únicos con `Set<String>` |
| `Assignment.workoutFromSnapshot` | Corregido (Bug 5) — usa snapshot, no catálogo |
| `scripts/admin_trainer_role.js` | Implementado — asignación de custom claim trainer |

---

## 3. Matriz de Requisitos

Estados: **V** = Verificado, **P** = Parcialmente verificado, **B** = Bloqueado por infraestructura, **F** = Defecto reproducido, **NV** = No verificado

### 3.1 Gestión de cuenta y eliminación

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-D01 | Cancelación/contraseña vacía/reauth fallida | `SettingsPage._deleteAccountFlow` | `account_deletion_test.dart` (3), `account_deletion_widget_test.dart` (7), `security_s8_test.dart` S8-D01 (4) | **V** lógica; **B** widget real SettingsPage sin mock Auth |
| S8-D02 | Email/password y Google | Ramas en `_deleteAccountFlow` | `account_deletion_widget_test.dart` | **P** lógica; **B** GoogleAuthProvider real |
| S8-D03 | Borrado real en Auth/Firestore | `deleteUserAccount` CF | `cf_delete.test.cjs` (6 tests) — requiere emuladores | **B** requiere emuladores activos |
| S8-D04 | >400 documentos por colección | Batches de 400 en `deleteSubcollection` | `cf_delete.test.cjs` fixture 401 docs | **B** requiere emuladores activos |
| S8-D05 | Perfil privado/raíz/Auth | Fases user_doc + auth de la CF | `cf_delete.test.cjs` | **B** requiere emuladores activos |
| S8-D06 | Caché/listeners/escrituras pendientes | `_deletionStarted`, `await _saveQueue` | `security_s8_test.dart` H14 (3 tests) | **V** guards simulados; **P** carreras concurrentes reales |
| S8-D07 | Memberships/completions/grupos/invitaciones | Fases memberships, completions, trainer_groups, invites | `security_s8_test.dart` H13 (3 tests) + `cf_delete.test.cjs` | **V** lógica; **B** ejecución CF contra emulador |
| S8-D08 | Fallos parciales y reintento | Fases idempotentes, `deletionPhase` persistido | `cf_delete.test.cjs` (1 test idempotencia) | **B** requiere emuladores activos |
| S8-D09 | Grupos del entrenador y terceros | Archivado (no eliminación), política documentada | `security_s8_test.dart` Grupo archivado (2 tests) | **V** modelo; **B** ejecución E2E |

### 3.2 Roles y autorización

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-R01 | Rol solo por claim (no email) | `firebase_profile_repository.dart:79` claim check | `security_s8_test.dart` H16 (4 tests) | **V** lógica de claim; **B** token real con/sin claim |
| S8-R02 | Usuario normal no puede crear grupos | `allow create: if trainer()` en rules | `test/firestore/access.test.cjs` | **B** requiere emulador Firestore |
| S8-R03 | Entrenador solo gestiona sus grupos | `groupOwner(gid)` en rules + CF check | `cf_http.test.cjs` (grupo ajeno) + `access.test.cjs` | **B** requiere emuladores activos |
| S8-R04 | CF verifica claim en cada llamada | `request.auth.token.trainer` en createAssignment | `cf_http.test.cjs` (alumno sin claim) | **B** requiere emuladores activos |
| S8-R05 | Rol revocado: CF rechaza (no confía en cliente) | Verificación server-side en cada CF call | Pendiente test específico | **P** documentado; **B** token con claim expirado |

### 3.3 Asignaciones

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-A01 | createAssignment valida todos los ejercicios (R3) | `isValidExerciseElement` índices 0-29 | `cf_http.test.cjs` índices 5 y 29 + `access.test.cjs` R3 (8 tests) | **B** requiere emuladores activos |
| S8-A02 | Creación directa desde Firestore bloqueada | `allow create: if false` en rules | `access.test.cjs` R3 creates directos | **B** requiere emulador Firestore |
| S8-A03 | startAt futuro permitido | `Timestamp.fromDate(startAt)` en CF | `cf_http.test.cjs` + `access.test.cjs` S8-O02 | **B** emulador; **V** lógica modelo `security_s8_test.dart` (7 tests) |
| S8-A04 | Update bloqueado excepto campo status | `allow update: if groupOwner && affectedKeys.hasOnly(['status'])` | `access.test.cjs` | **B** requiere emulador Firestore |
| S8-A05 | Grupo archivado rechaza nuevas asignaciones | `if (group.archived)` en createAssignment | `cf_http.test.cjs` (1 test) | **B** requiere emuladores activos |

### 3.4 Grupos, adherencia y snapshot

| ID | Criterio | Implementación | Prueba | Estado |
|----|----------|---------------|--------|--------|
| S8-G01 | Grupo archivado bloquea nuevos miembros | `!get(group).archived` en members rule | `access.test.cjs` | **B** requiere emulador |
| S8-O03 | workoutFromSnapshot usa snapshot invariante | `Assignment.workoutFromSnapshot` | `security_s8_test.dart` S8-O03 (4 tests) | **V** |
| S8-O04 | Adherencia por días únicos, tope 100% | `GroupMember.recordCompletion`, `Set<String>` | `security_s8_test.dart` S8-O04 (5 tests) + `account_deletion_test.dart` (5 tests) | **V** |
| S8-O05 | Índice de membresías `userGroupMemberships/{uid}` | Cliente al unirse; CF al eliminar | `security_s8_test.dart` H13 | **V** lógica; **B** write/read real emulador |

---

## 4. Hallazgos de VALIDACION_SPRINTS_6_7_8.md — Estado S8

| Hallazgo | Descripción | Estado en S8 |
|----------|------------|--------------|
| H13 | Eliminación deja referencias (completions, grupos, memberships) | **P** — CF cubre completions via collectionGroup, memberships via índice, invitaciones y grupos archivados. Tests en `security_s8_test.dart`. Verificación E2E pendiente con emuladores. |
| H14 | Escrituras no drenadas antes del borrado | **P** — `_deletionStarted=true` antes del CF call; `await _saveQueue.catchError` drena cola. Tests en `security_s8_test.dart` H14. Carrera real no reproducida en test nativo. |
| H15 | aiSource sin validación de tipo/tamaño | **V** — Regla: `text(d.aiSource, 64)` validado en rules; test `access.test.cjs` H15. |
| H16 | Rol visual por email, no por claim | **V** — Corregido: `token.claims?['trainer'] == true`. Tests en `security_s8_test.dart` H16 (4 tests). |
| H18 | Límites de peso discrepantes | **P** — Regla: ≥20, ≤500. Store: >0 y <500. Mínimo en cliente (no regla) podría dejar 19kg local. No corregido en S8 (fuera de alcance principal). |

---

## 5. Resultados de Regresión

### 5.1 Línea base (inicio de rama S8)

```
Flutter unit/widget tests    — 349/349  PASS
  (commit base 622344f de ccortinez/sprint-7-inteligencia-artificial)
```

### 5.2 Después de nuevos tests S8

```
Flutter unit/widget tests    — 384/384  PASS  (2026-11-30)
  +35 nuevos tests en test/security_s8_test.dart
```

**Desglose de nuevos tests:**

| Suite | Tests nuevos | Total |
|-------|-------------|-------|
| `test/security_s8_test.dart` | 35 (nuevo) | 35 |
| **Total proyecto** | +35 | **384** |

### 5.3 Flutter analyze

Pendiente de ejecutar en esta sesión — sin cambios en lib/ más allá de los ya aprobados.

### 5.4 Tests Firestore Rules (67/67 anteriores)

Requieren `firebase emulators:start --only auth,firestore`. No ejecutados en esta sesión. Sin cambios en `firestore.rules`.

### 5.5 Cloud Functions tests (16/16 anteriores)

Requieren `firebase emulators:start --only auth,firestore,functions`. No ejecutados en esta sesión. Sin cambios en `functions/src/index.ts`.

---

## 6. Arquitectura de Seguridad

### 6.1 Capas de protección

```
Cliente Flutter
  └── reautenticación reciente (<5 min vía auth_time server-side)
  └── _deletionStarted: bloquea escrituras locales antes de CF call
  └── _saveQueue drenada antes de CF call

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
```

### 6.2 Modelo de roles

```
Rol entrenador:
  - Asignado SOLO vía scripts/admin_trainer_role.js (Admin SDK)
  - Almacenado como Firebase Auth custom claim: { trainer: true }
  - Verificado en Firestore Rules: request.auth.token.get('trainer', false) == true
  - Verificado en CF: request.auth.token.trainer
  - Verificado en cliente: token.claims?['trainer'] == true (no email)

Rol alumno:
  - Sin custom claims
  - Accede a grupos vía código de invitación
  - Puede leer assignments del grupo
  - Puede crear completions de su propiedad
```

---

## 7. Validaciones Nativas Pendientes

| ID | Descripción | Prerequisito |
|----|-------------|--------------|
| S8-D03 | Borrado real Auth+Firestore contra emulador | `firebase emulators:start --only auth,firestore,functions` |
| S8-D04 | Fixture >400 docs elimina correctamente | Emuladores + `node --test test/cf_delete.test.cjs` |
| S8-R02 | Usuario sin claim no puede crear grupos | Emulador Firestore + `node --test test/firestore/access.test.cjs` |
| S8-A01 | createAssignment valida índices 5 y 29 | Emuladores + `node --test test/cf_http.test.cjs` |
| S8-A02 | Creates directos bloqueados por reglas | Emulador Firestore |
| S8-E01 | Build debug/release Android e iOS | Android SDK + cuenta Apple Developer |
| S8-E03 | Piloto ≥15 participantes | Despliegue productivo + usuarios reales |

---

## 8. Pendientes Específicos para Codex

| # | Ítem | Prioridad |
|---|------|-----------|
| 1 | Ejecutar `node --test test/cf_delete.test.cjs` contra emuladores con fixtures | Alta |
| 2 | Ejecutar `node --test test/cf_http.test.cjs` verificando R3 índices 5 y 29 | Alta |
| 3 | Ejecutar `node --test test/firestore/*.test.cjs` — confirmar 67/67 sin regresión | Alta |
| 4 | Desplegar Firestore Rules (`firestore deploy --only firestore:rules`) | Alta (requiere Blaze) |
| 5 | Desplegar Cloud Functions | Alta (requiere Blaze) |
| 6 | Asignar claim trainer a usuarios del piloto via `scripts/admin_trainer_role.js` | Media |
| 7 | Validar recorrido E2E de eliminación de cuenta en simulador/dispositivo | Media |
| 8 | Build iOS para TestFlight / APK Android | Media |
| 9 | Piloto ≥15 participantes y métricas | Alta (prerequisito: steps 4-8) |

---

*Restricciones respetadas: sin Blaze, sin Firebase remoto, sin merge a main, sin Sprint 9.*
