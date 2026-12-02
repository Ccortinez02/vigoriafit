# VigoriaFit — Matriz de Pruebas Consolidada (Sprints 1–8 + rc9)

**Versión de referencia:** 1.6.2 (rc9)  
**Fecha de consolidación:** 2026-12-01  
**Repositorio:** https://github.com/Ccortinez02/vigoriafit

---

## Leyenda

| Campo | Descripción |
|-------|-------------|
| Tipo | UNIT / INTEG / E2E / SEG / OFFLINE / SYNC / IA / COMPAT |
| Env | local / emulador / dispositivo / CI |
| Estado | ✅ PASS / ❌ FAIL / ⚠️ PARCIAL / 🔲 NO EJECUTADO |

---

## Sprint 1 — Perfil de Usuario y Onboarding

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S1-U01 | H01 | Crear perfil con datos válidos (nombre, goal, level, daysPerWeek, hasGym) | Documento Firestore creado con todos los campos | Documento creado | 2026-09 | rc1 | local | UNIT | ✅ |
| S1-U02 | H01 | Crear perfil con datos inválidos (level fuera de rango) | Validación rechaza | Rechazado | 2026-09 | rc1 | local | UNIT | ✅ |
| S1-U03 | H02 | Onboarding completa flujo sin intervención Admin SDK | Usuario pasa pantallas y queda onboarded=true | Completado | 2026-11 | rc9/96c4181 | emulador | E2E | ✅ |
| S1-U04 | H01 | fromMap/toMap round-trip de Profile | Sin pérdida de datos | Consistente | 2026-10 | rc4 | local | UNIT | ✅ |

---

## Sprint 2 — Persistencia y Plan de Entrenamiento

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S2-U01 | H03 | Generar plan semanal según goal/level/daysPerWeek | Plan con N días, workouts compatibles | Plan generado | 2026-09 | rc2 | local | UNIT | ✅ |
| S2-U02 | H03 | Plan se persiste en Firestore | Documento legible en re-apertura | Persistido | 2026-09 | rc2 | emulador | INTEG | ✅ |
| S2-U03 | H04 | Perfil actualizable (settings ±steppers) | Cambios se reflejan en Firestore | Actualizado | 2026-11 | rc9/a26ce88 | emulador | E2E | ✅ |
| S2-U04 | H04 | 5 controles ±: Días/sem, Edad, Estatura, Peso actual, Peso meta | Cada control modifica solo su campo | 5/5 correctos | 2026-12-01 | rc9/96c4181 | emulador | E2E | ✅ |

---

## Sprint 3 — Seguimiento de Sesiones

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S3-U01 | H05 | Iniciar sesión de entrenamiento | session creada con status=active | Creada | 2026-10 | rc3 | local | UNIT | ✅ |
| S3-U02 | H06 | Finalizar sesión con ejercicios completados | session status=completed, finishedAt presente | Completada | 2026-10 | rc3 | emulador | INTEG | ✅ |
| S3-U03 | H06 | Finalizar desde tarjeta Mi grupo (groupId presente) | logCompletion llamado, completion en Firestore | Registrado | 2026-12-01 | rc9/96c4181 | emulador | E2E | ✅ |
| S3-U04 | H07 | Historial de sesiones recuperable | Lista de sesiones ordenada por fecha | Recuperado | 2026-10 | rc3 | emulador | INTEG | ✅ |
| S3-U05 | H05 | Iniciar sesión desde home (sin groupId) | session creada, groupId=null | groupId=null | 2026-12-01 | rc9 | emulador | INTEG | ✅ |

---

## Sprint 4 — Coach IA

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S4-U01 | H08 | Consulta coach con contexto de perfil | Respuesta contextualizada | Respuesta recibida | 2026-10 | rc4 | local (mock) | UNIT | ✅ |
| S4-U02 | H08 | Coach rechaza consulta sin perfil | Error o respuesta genérica | Manejado | 2026-10 | rc4 | local (mock) | UNIT | ✅ |
| S4-U03 | H08 | Concurrencia: dos consultas simultáneas | Sin race condition | Sin error | 2026-10 | rc4 | local (mock) | UNIT | ✅ |
| S4-U04 | H08 | Coach IA con Gemini real | Respuesta coherente en español | Respuesta válida | 2026-11 | S7/7e5a420 | local | IA | ✅ |
| S4-U05 | H08 | Valores desproporcionados (peso 500 kg) rechazados | Coach no acepta | Rechazado | 2026-10 | rc4 | local (mock) | UNIT | ✅ |

---

## Sprint 5 — Escáner Nutricional

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S5-U01 | H09 | Escanear imagen de alimento con Gemini real | Nombre, calorías, macros reconocidos | Reconocido | 2026-11 | S7/7e5a420 | local | IA | ✅ |
| S5-U02 | H09 | Parser de respuesta Gemini (calorías, proteínas) | Valores numéricos extraídos correctamente | Extraídos | 2026-10 | rc5 | local (mock) | UNIT | ✅ |
| S5-U03 | H10 | Widget FoodScannerPage muestra resultado | UI renderiza nombre + macros | Renderizado | 2026-11 | 622344f | local | UNIT | ✅ |
| S5-U04 | H10 | Búsqueda en catálogo de alimentos | Resultados filtrados correctamente | Filtrado | 2026-10 | rc5 | local | UNIT | ✅ |

---

## Sprint 6 — Grupos y Entrenadores

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S6-I01 | H11 | Crear grupo de entrenamiento | Documento en groups/ con trainerId | Creado | 2026-11 | S6/5ffae65 | emulador | INTEG | ✅ |
| S6-I02 | H11 | Unirse a grupo con código correcto | Documento en members/ creado | Creado | 2026-11 | S6 | emulador | INTEG | ✅ |
| S6-I03 | H11 | Unirse con código incorrecto | Error con mensaje claro | Error correcto | 2026-11 | S6 | emulador | INTEG | ✅ |
| S6-I04 | H12 | Abandonar grupo | Doc members/{uid} eliminado | Eliminado | 2026-11 | 4ba9712 | emulador | INTEG | ✅ |
| S6-E01 | H11 | E2E: login entrenador + crear grupo (código 603433) | Grupo visible para trainer | ✅ | 2026-12-01 | rc9/96c4181 | emulador | E2E | ✅ |
| S6-E02 | H11 | E2E: alumno se une al grupo | Aparece en lista de miembros | ✅ | 2026-12-01 | rc9/96c4181 | emulador | E2E | ✅ |

---

## Sprint 7 — Integración avanzada IA + Coach

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S7-I01 | H15 | Integration test Coach + Escáner con MockAiAdapter | Flujo completo sin Gemini real | ✅ | 2026-11 | feca285 | emulador | INTEG | ✅ |
| S7-I02 | H15 | Aislamiento A→B: sesiones de distintos usuarios no se mezclan | Datos separados por UID | Aislados | 2026-11 | 622344f | emulador | INTEG | ✅ |
| S7-U01 | H16 | Presupuesto calórico: 2 comidas + 1 snack | Suma correcta vs objetivo | Correcto | 2026-11 | a662d06 | local | UNIT | ✅ |

---

## Sprint 8 — Seguridad y Validación

| ID | HU | Caso de prueba | Esperado | Obtenido | Fecha | Commit/Versión | Env | Tipo | Estado |
|----|-----|----------------|----------|----------|-------|----------------|-----|------|--------|
| S8-S01 | H17 | Reglas Firestore: usuario no puede leer perfil de otro | Denegado | Denegado | 2026-11 | 62a8f5b | emulador | SEG | ✅ |
| S8-S02 | H17 | Reglas: entrenador puede leer completions del grupo | Permitido | Permitido | 2026-11 | 62a8f5b | emulador | SEG | ✅ |
| S8-S03 | H17 | Reglas: alumno no puede crear grupo | Denegado | Denegado | 2026-11 | 62a8f5b | emulador | SEG | ✅ |
| S8-S04 | H18 | Validación peso imperial (libras → kg) canónica | Conversión correcta 0.453592 | Correcto | 2026-11 | 21ba830 | local | UNIT | ✅ |
| S8-I01 | H13 | Cloud Function createAssignment: 404 cuando grupo no existe | HTTP 404 | 404 | 2026-11 | ee9015a | emulador | INTEG | ✅ |
| S8-I02 | H14 | CF createAssignment: concurrencia — dos creaciones simultáneas | Sin duplicados | Sin duplicados | 2026-11 | ee9015a | emulador | INTEG | ✅ |
| S8-I03 | H13 | CF: assignmentId presente en exercisesSnapshot | Campo presente | Presente | 2026-12-01 | rc9/120facf | emulador | INTEG | ✅ |
| S8-I04 | H13 | exerciseSnapshotFrom: sets como int | sets es integer | int correcto | 2026-12-01 | rc9/120facf | local | UNIT | ✅ |
| S8-I05 | H13 | exerciseSnapshotFrom: restSecs siempre presente | restSecs en snapshot | Presente | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-I06 | H13 | round-trip "40 seg" → sets=40, reps=null | sets=40, sin reps | Correcto | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-I07 | H13 | round-trip "3 x 30 seg" → reps=null (no captura 30) | reps ausente | Correcto | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-I08 | H13 | round-trip "3 x 15" → sets=3, reps=15 | sets=3, reps=15 | Correcto | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-I09 | H13 | round-trip "AMRAP" → sets=1 (fallback) | sets=1, reps=null | Correcto | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-I10 | H13 | round-trip restSecs=0 → siempre presente | restSecs=0 presente | Correcto | 2026-12-01 | rc9/96c4181 | local | UNIT | ✅ |
| S8-S05 | H17 | 47/47 security_s8_test.dart | Todos pasan | 47/47 | 2026-12-01 | rc9/96c4181 | emulador | SEG | ✅ |

---

## rc9 — Integration Tests (30/30)

| ID | Descripción | Esperado | Obtenido | Fecha | Commit | Env | Tipo | Estado |
|----|-------------|----------|----------|-------|--------|-----|------|--------|
| RC9-I01 | Crear perfil de usuario completo | Firestore doc presente | ✅ | 2026-12-01 | a26ce88 | emulador | INTEG | ✅ |
| RC9-I02 | Actualizar perfil (settings) | Cambios persistidos | ✅ | 2026-12-01 | a26ce88 | emulador | INTEG | ✅ |
| RC9-I03 | Crear grupo (trainer) | groups/{id} creado | ✅ | 2026-12-01 | a26ce88 | emulador | INTEG | ✅ |
| RC9-I04..30 | 27 casos adicionales (asignación, sesiones, cumplimiento) | Según contrato | 27/27 ✅ | 2026-12-01 | a26ce88 | emulador | INTEG | ✅ |

---

## rc9 — E2E completo (10/10)

| Paso | Descripción | Resultado | Fecha | Env |
|------|-------------|-----------|-------|-----|
| E2E-01 | Login entrenador (custom claim trainer:true) | ✅ | 2026-12-01 | Emulador Android |
| E2E-02 | Crear grupo (código 603433) | ✅ | 2026-12-01 | Emulador Android |
| E2E-03 | Alumno incorporado al grupo | ✅ | 2026-12-01 | Emulador Android |
| E2E-04 | Asignación de rutina (Full body, 3 d/sem) | ✅ | 2026-12-01 | Emulador Android |
| E2E-05 | Finalización workout desde tarjeta Mi grupo | ✅ | 2026-12-01 | Emulador Android |
| E2E-06 | Persistencia de sesión (1 racha, Progreso) | ✅ | 2026-12-01 | Emulador Android |
| E2E-07 | Historial visible para entrenador (33%, 1 sesión, 6 ejercicios) | ✅ | 2026-12-01 | Emulador Android |
| E2E-08 | Cumplimiento semanal (33%, 1/3 d) | ✅ | 2026-12-01 | Emulador Android |
| E2E-09 | 5 controles ± en Ajustes | ✅ | 2026-12-01 | Emulador Android |
| E2E-10 | Persistencia después de reiniciar | ✅ | 2026-12-01 | Emulador Android |

---

## Resumen global

| Categoría | Total | PASS | FAIL | % |
|-----------|-------|------|------|---|
| Unit tests | 396 | 396 | 0 | 100 % |
| Integration tests (emulador) | 30 | 30 | 0 | 100 % |
| E2E manual | 10 | 10 | 0 | 100 % |
| Security tests (S8) | 47 | 47 | 0 | 100 % |
| **Total** | **483** | **483** | **0** | **100 %** |

---

## Tests NO ejecutados / pendientes

| ID | Categoría | Descripción | Razón |
|----|-----------|-------------|-------|
| OFF-01 | OFFLINE | Sincronización offline → online | Requiere control de red en dispositivo físico |
| COMPAT-01 | COMPAT | Compatibilidad iOS (iPhone físico) | Tests H19–H22 ejecutados en dispositivo, sin suite automatizada |
| COMPAT-02 | COMPAT | Compatibilidad Android 10, 12, 14 | Solo validado en emulador Pixel 5 API 34 |
| PERF-01 | PERF | Cold start < 3s | Sin instrumentación formal |
| PERF-02 | PERF | Tiempo respuesta Firestore | Sin instrumentación formal |
