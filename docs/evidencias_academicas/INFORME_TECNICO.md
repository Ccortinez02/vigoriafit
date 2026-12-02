# VigoriaFit — Evidencias Técnicas para Informe Final TIHI84

**Versión de referencia:** 1.6.2 (rc9)  
**VersionCode:** 20  
**Commit de compilación:** `96c4181`  
**Tag:** `v0.9.0-rc9`  
**Fecha de cierre:** 2026-12-01  
**Repositorio:** https://github.com/Ccortinez02/vigoriafit

---

## 1. Pipeline CI/CD

### 1.1 Arquitectura

```
Push / PR → GitHub Actions CI
  ├── Job 1: lint        → flutter analyze
  ├── Job 2: test        → flutter test --coverage + genhtml
  │                      → Artefactos: lcov.info, coverage/html
  └── Job 3: build-apk  → flutter build apk --debug
                         → Artefacto: app-debug.apk (CI only)

Distribución productiva (SEPARADA, manual):
  └── Firebase App Distribution (aprobación explícita del desarrollador)
      └── APK firmado con keystore privado (NO en repositorio)
```

**Diferenciación CI ↔ Distribución:**
- **CI:** debug keystore público, automático en push/PR, solo para validación de compilación
- **Distribución productiva:** keystore privado `CN=VigoriaFit`, compilación local, aprobación manual, Firebase App Distribution grupo `piloto-vigoriafit`

### 1.2 Archivo YAML

Ver: `.github/workflows/ci.yml` (commit `e0e29e7`, rama `main`)

### 1.3 Primera ejecución CI

| Atributo | Valor |
|----------|-------|
| Run ID | 46785441071 |
| Trigger | push (commit `e0e29e7`) |
| Fecha | 2026-12-02 |
| Workflow | CI — VigoriaFit |
| URL | https://github.com/Ccortinez02/vigoriafit/actions/runs/46785441071 |
| Estado | ver sección CI en matrices |

---

## 2. Cobertura de código

**Comando:** `flutter test --coverage`  
**Fecha de medición:** 2026-12-01  
**Versión:** rc9 / commit `96c4181`

### 2.1 Resultados globales

| Métrica | Valor |
|---------|-------|
| Líneas totales instrumentadas | 3.537 |
| Líneas cubiertas | 1.843 |
| **Cobertura global** | **52,1 %** |
| Meta RNF06 | 80 % |
| **Brecha** | **−27,9 %** |
| Tests pasados | 396 / 396 |

> **NOTA:** El porcentaje de tests aprobados (396/396 = 100 %) NO es igual a la cobertura de código (52,1 %). Son métricas independientes. La cobertura mide qué fracción de líneas de código fuente fueron ejecutadas al menos una vez durante los tests.

### 2.2 Cobertura por módulo

| Módulo | Cubiertas | Total | % |
|--------|-----------|-------|---|
| `widgets/` | 28 | 34 | 82,4 % |
| `models/` | 379 | 498 | 76,1 % |
| `pages/` | 466 | 658 | 70,8 % |
| `data/` | 63 | 106 | 59,4 % |
| `services/` | 886 | 2.188 | 40,5 % |
| `core/` | 21 | 53 | 39,6 % |

### 2.3 Archivos con menor cobertura

| Archivo | Cobertura | Razón |
|---------|-----------|-------|
| `models/week_plan.dart` | 0,0 % | Sin tests unitarios directos |
| `services/alarm_service.dart` | 0,0 % | Integración con plataforma nativa |
| `services/notifications.dart` | 0,0 % | Requiere permisos del SO |
| `services/firebase_profile_repository.dart` | 0,0 % | Integración Firebase (cubierta por integration tests) |
| `services/sync_state.dart` | 0,0 % | Estado en memoria, sin tests unitarios |
| `services/auth_service.dart` | 2,7 % | Integración Firebase Auth |
| `services/trainer_service.dart` | 2,7 % | Integración Firestore + integration tests |
| `services/workout_session_service.dart` | 19,3 % | Integración Firestore |
| `services/coach.dart` | 24,6 % | Integración Gemini AI |
| `services/food_service.dart` | 29,4 % | Integración Gemini AI + Firestore |

### 2.4 Criterios de exclusión

Los archivos excluidos del reporte CI son:
- `*/generated/*` — código generado por `flutter_gen`
- `*/l10n/*` — localización generada
- `firebase_options.dart` — generado por FlutterFire CLI
- `**/*.g.dart` — generados por `build_runner`

### 2.5 Análisis de la brecha

La cobertura de 52,1 % versus la meta de 80 % se explica principalmente por:

1. **Capa de servicios (40,5 %):** Los servicios que integran Firebase, Gemini y notificaciones del SO no son testables por unidad sin mocks completos. Los integration tests validan estas rutas pero lcov no los contabiliza.
2. **Estrategia real del proyecto:** 30 integration tests contra Firebase Emulator (100 % pasan) + 396 unit tests cubriendo modelos y lógica de negocio.
3. **Sprint 7–8:** El Coach IA y Escáner Nutricional usan MockAiAdapter en tests pero las implementaciones reales de `coach.dart` / `ai_adapter.dart` quedan sin cobertura lcov.

**Recomendación académica:** Medir cobertura combinada (unit + integration) o ajustar la meta RNF06 al 60 % para cobertura lcov pura, complementada con la suite de integration tests reales.

---

## 3. APK firmado rc9

| Atributo | Valor |
|----------|-------|
| Archivo | `app-release.apk` |
| Versión | 1.6.2 |
| VersionCode | 20 |
| Commit | `96c4181` |
| Tamaño | 67 MB |
| SHA-256 | `ad04f9958c458a0b2ce4c9f2b1f112f1538e9e23b260c7a6773754d7db021f85` |
| Firma CN | `CN=VigoriaFit, OU=Dev, O=VigoriaFit, L=Santiago, ST=RM, C=CL` |
| Cert SHA-256 | `b1287fcd6e102077ae4e23a307b91ab0a1b1946af5188ab8e48dfab706c21bf2` |
| Firebase | Producción `vigoria-fe224`, USE_EMULATOR=false |
| Distribución | Firebase App Distribution, grupo `piloto-vigoriafit` |
| Release ID | `72ltn1nbs6lbg` |

---

## 4. KPI y SLA — Estado de mediciones

### 4.1 Indicadores con evidencia real

| KPI | Valor medido | Fecha | Fuente |
|-----|-------------|-------|--------|
| Tests unitarios aprobados | 396/396 (100 %) | 2026-12-01 | `flutter test` local |
| Integration tests aprobados | 30/30 (100 %) | 2026-12-01 | `flutter test integration_test/` + Firebase Emulator |
| Cobertura lcov (unit) | 52,1 % | 2026-12-01 | `flutter test --coverage` |
| E2E pasos aprobados | 10/10 (100 %) | 2026-12-01 | Emulador Android manual |
| Security tests (S8) | 47/47 (100 %) | 2026-12-01 | `security_s8_test.dart` |
| Firestore completions.userId índice | READY (COLLECTION + COLLECTION_GROUP) | 2026-12-01 | Firebase Console / query real |
| Perfiles legados en producción | 0 / 267 usuarios compatibles | 2026-12-01 | `audit_d_s8_04.js` |

### 4.2 Indicadores SIN evidencia real medida

| KPI | Meta | Estado | Razón |
|-----|------|--------|-------|
| Tiempo inicio aplicación (cold start) | < 3 s | ❌ Sin medir | Requiere dispositivo físico + cronómetro |
| Tiempo carga pantalla principal | < 1 s | ❌ Sin medir | No instrumentado en código |
| Tiempo respuesta Firestore (lectura) | < 500 ms | ❌ Sin medir | Logs de Firebase Analytics pendientes |
| Tiempo respuesta Coach IA | < 5 s | Parcial | Medido informalmente en Sprint 7, sin registro formal |
| Tiempo procesamiento escáner | < 3 s | Parcial | Medido informalmente en Sprint 7, sin registro formal |
| Sincronización offline → online | < 2 s | ❌ Sin medir | Requiere test de conectividad controlado |
| Estabilidad (tasa de crash) | < 1 % | ❌ Sin Firebase Crashlytics activo | App Check + Crashlytics pendiente configuración |

> **Declaración honesta:** Los KPI marcados como "Sin medir" no tienen evidencia formal. No se fabrican valores. Se recomienda para la defensa citar los indicadores medidos y reconocer los pendientes como trabajo futuro.

---

## 5. Estrategia de Respaldo y Recuperación

### 5.1 Versionamiento de código

| Aspecto | Implementación |
|---------|---------------|
| VCS | Git + GitHub (`Ccortinez02/vigoriafit`) |
| Ramas | `main` (producción), `fix/*`, `feat/*`, `chore/*` |
| Tags | `v0.9.0-rc1` a `v0.9.0-rc9` (incrementales) |
| PRs | 9 pull requests mergeados con historial completo |
| Protección de main | Merge vía PR (manual) |

**Recuperación ante código perdido:**
```bash
git checkout v0.9.0-rc9       # restaurar al estado rc9
git checkout 96c4181          # commit exacto del APK
```

### 5.2 Respaldo de Firestore (producción)

| Aspecto | Estado |
|---------|--------|
| Export automático | ❌ No configurado (pendiente) |
| Export manual | Manual vía `firebase firestore:export` |
| Frecuencia | No definida |
| Ubicación | No definida (Cloud Storage bucket pendiente) |

**Propuesta de respaldo manual verificable:**
```bash
firebase firestore:export gs://vigoria-fe224.appspot.com/backups/$(date +%Y%m%d) \
  --project vigoria-fe224
```

**Propuesta de restauración (entorno aislado — Emulator):**
```bash
# 1. Exportar producción
firebase firestore:export ./backup_local --project vigoria-fe224
# 2. Iniciar emulador con datos importados
firebase emulators:start --import ./backup_local
# 3. Verificar integridad de datos en emulador (sin tocar producción)
```

### 5.3 RPO y RTO definidos

| Indicador | Valor propuesto | Estado |
|-----------|----------------|--------|
| RPO (Recovery Point Objective) | 24 horas | Propuesto, no probado |
| RTO (Recovery Time Objective) | 2 horas | Propuesto, no probado |

> No existe una prueba de restauración real ejecutada. Se propone realizar prueba aislada en Firebase Emulator en Sprint 9 o como actividad pre-producción.

---

## 6. Estado de evidencias académicas

| Evidencia | Estado | Archivo/Referencia |
|-----------|--------|--------------------|
| Workflow CI/CD (.yml) | ✅ Completo | `.github/workflows/ci.yml` |
| Primera ejecución CI | ✅ Disparada | Run ID 46785441071 (ver resultado en Actions) |
| Cobertura lcov.info | ✅ Generado | `coverage/lcov.info` |
| Reporte HTML cobertura | ⚠️ Parcial | Generado por CI en ubuntu (lcov no disponible en macOS local sin instalar) |
| Matriz de pruebas S1–rc9 | ✅ Completo | `docs/evidencias_academicas/matrices/MATRIZ_PRUEBAS.md` |
| KPI medidos | ⚠️ Parcial | Sección 4 de este informe |
| KPI sin evidencia | ✅ Declarado | Sección 4.2 |
| Backup Firestore | ⚠️ Propuesto | Sección 5.2 (sin ejecución productiva) |
| APK firmado rc9 | ✅ Completo | SHA-256 `ad04f9...` |
| Firebase App Distribution | ✅ Completo | Release ID `72ltn1nbs6lbg` |
| Tags git rc1–rc9 | ✅ Completo | `git tag --list 'v0.9.0-rc*'` |
| Auditoría D-S8-04 | ✅ Completo | 0 perfiles legados, 267 compatibles |
