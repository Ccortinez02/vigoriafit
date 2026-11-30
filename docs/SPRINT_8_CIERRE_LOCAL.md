# Sprint 8 — Cierre de Validación Local

**Fecha:** 2026-11-30  
**Rama:** `ccortinez/sprint-8-seguridad-entrenadores`  
**Commit base:** `622344f` (Sprint 7)  
**Redactor:** ccortinez@soluciones.cl

---

## 1. Resumen Ejecutivo

Sprint 8 completamente desarrollado y validado a nivel local dentro de las restricciones autorizadas (sin Blaze, sin deploy remoto, sin emuladores en esta sesión).

| Categoría | Estado |
|-----------|--------|
| Nuevos tests unitarios (security_s8_test.dart) | 35/35 PASS |
| Regresión total (flutter test) | 384/384 PASS |
| Regresión S7 integration tests | Pendiente (sin emuladores en esta sesión) |
| Regresión Firestore Rules | Pendiente (sin emuladores en esta sesión) |
| Regresión CF HTTP tests | Pendiente (sin emuladores en esta sesión) |
| Nuevas implementaciones S8 | Preservadas íntegramente de rama original |
| Documentación | Completa |

---

## 2. Inventario de Avances Existentes Preservados

Todos los avances de la rama original `ccortinez/sprint8-eliminacion-piloto-entrega` están presentes via la cadena de sprints:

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
| Bug Android Firebase options | `firebase_options.dart` | ✅ Preservado |
| Bug `startAt` conserva fecha | `createAssignment` CF | ✅ Preservado |
| Bug `aiSource` en reglas | `hasOnly([..., 'aiSource'])` | ✅ Preservado |

---

## 3. Nuevas Pruebas Unitarias S8

**Archivo:** `test/security_s8_test.dart` (+35 tests nuevos)

| Grupo | Tests | Criterio |
|-------|-------|---------|
| S8-O02: Assignment.isEffective | 7 | startAt futuro, status, endAt, purgeable |
| S8-O03: workoutFromSnapshot | 4 | Snapshot invariante, orden, 30 ejercicios |
| S8-O04: GroupMember adherencia | 5 | Días únicos, tope 100%, lastWorkoutAt |
| S8-D01: Lógica de eliminación | 4 | Confirmación, contraseña vacía, Google |
| H14: Escrituras bloqueadas | 3 | _deletionStarted, await _saveQueue |
| H13: Colecciones cubiertas | 3 | Subcollections, memberships, archivado |
| H16: Rol desde claim | 4 | Claim vs email, casos límite |
| Assignment serialización | 3 | toMap/fromMap, exerciseSnapshotFrom |
| Grupo archivado | 2 | Modelo de datos, purgeable |

---

## 4. Regresión Completa

### 4.1 Unit/widget tests (ejecutados)

```
Flutter unit/widget tests    — 384/384  PASS  (2026-11-30)
  Línea base S7:        349/349
  Nuevos tests S8:       +35
  Total:                384/384
```

### 4.2 Flutter analyze (pendiente en esta sesión)

Ejecutar: `flutter analyze` — sin cambios en `lib/` más allá de los ya aprobados en S6/S7.

### 4.3 Integration tests S6/S7, CF y Firestore Rules

Requieren emuladores activos. No ejecutados en esta sesión (sin emuladores reservados para S8).

Línea base anterior (VALIDACION_SPRINTS_6_7_8.md):
- Firestore Rules: 67/67 (con emuladores, sesión anterior de Codex)
- CF HTTP: 16/16 (con emuladores, sesión anterior de Codex)
- S7 integration: 9/9 (ejecutado el 2026-11-30 en sesión anterior)
- S6 integration: 9/9

Sin cambios en `firestore.rules`, `functions/src/index.ts`, ni en los tests de integración → regresión esperada idéntica.

---

## 5. Hallazgos Resueltos en S8

| Hallazgo | Resolución | Tests |
|----------|-----------|-------|
| H16: Rol visual por email | Corregido: `token.claims?['trainer'] == true` | 4 tests en security_s8_test |
| Bug 4: Adherencia por sesiones (no días) | Corregido: `Set<String>` de fechas | 5 tests en account_deletion_test + 5 en security_s8_test |
| Bug 5: `_startAssigned` sin snapshot | Corregido: `a.workoutFromSnapshot(workout)` | 4 tests en security_s8_test |
| H15: aiSource sin validación tipo | Corregido en reglas: `text(d.aiSource, 64)` | access.test.cjs H15 |

## 6. Hallazgos Abiertos (Pendientes Codex/Infraestructura)

| Hallazgo | Descripción | Acción Requerida |
|----------|------------|-----------------|
| H13 | Verificación E2E de residuos post-eliminación | `cf_delete.test.cjs` contra emuladores |
| H14 | Carrera real entre escritura y eliminación | Test nativo con emuladores |
| H18 | Límites de peso discrepantes (cliente vs reglas) | Acordar rango y alinear |
| S8-D03 | Borrado real Auth+Firestore | Emuladores + CF deploy |
| S8-E01 | Build distribución iOS/Android | Android SDK + cuenta Apple |
| S8-E03 | Piloto ≥15 participantes | Despliegue productivo |

---

## 7. Diferenciación: Implementado vs Validado

| Componente | Implementado | Verificado unitariamente | Verificado emulador | Verificado UI | Pendiente dispositivo | Pendiente producción |
|-----------|:---:|:---:|:---:|:---:|:---:|:---:|
| `deleteUserAccount` CF | ✅ | ⚠️ simulado | ⚠️ sesión anterior | ❌ | ❌ | ❌ |
| Firestore Rules | ✅ | — | ⚠️ sesión anterior | — | — | ❌ |
| `createAssignment` CF | ✅ | ⚠️ simulado | ⚠️ sesión anterior | ❌ | ❌ | ❌ |
| Rol desde claim | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| Adherencia días únicos | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| workoutFromSnapshot | ✅ | ✅ | ❌ | ❌ | ❌ | ❌ |
| Assignment.isEffective | ✅ | ✅ | — | ❌ | ❌ | ❌ |
| SettingsPage delete flow | ✅ | ✅ lógica | ❌ | ❌ | ❌ | ❌ |
| deletionLocks guard | ✅ | ✅ simulado | ❌ | ❌ | ❌ | ❌ |
| Piloto ≥15 | ❌ | — | — | — | — | ❌ |

---

## 8. Commits de Esta Sesión

Ver `git log ccortinez/sprint-8-seguridad-entrenadores` — commit único de validación S8.

---

*Restricciones respetadas: sin Blaze, sin cuentas productivas, sin Firebase remoto, sin merge a main, sin Sprint 9.*
