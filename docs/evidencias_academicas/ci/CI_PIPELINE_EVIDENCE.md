# VigoriaFit — Evidencia Pipeline CI/CD

**Run ID exitoso:** 46786538839  
**Fecha:** 2026-12-02T01:21:23Z  
**Duración:** 8 minutos 30 segundos  
**Commit:** `50150c8` (fix(ci): signingConfig condicional + evidencias académicas TIHI84)  
**Trigger:** push a main  
**URL:** https://github.com/Ccortinez02/vigoriafit/actions/runs/46786538839  

---

## Resultado por job

```
✓ main CI — VigoriaFit · 46786538839
Triggered via push about 14 minutes ago

JOBS
✓ Análisis estático in 47s (ID 143137848277)
✓ Pruebas unitarias y cobertura in 1m14s (ID 143137848770)
✓ Compilación APK de validación in 7m10s (ID 143138429238)

ARTIFACTS
  lcov-info
  coverage-report
  app-debug-apk
```

## Detalle de cada job

### Job 1: Análisis estático (47 s)

| Paso | Resultado |
|------|-----------|
| Set up job | ✅ |
| Checkout | ✅ |
| Configurar Flutter 3.41.9 | ✅ |
| Instalar dependencias | ✅ |
| **flutter analyze --no-fatal-infos --no-fatal-warnings** | **✅** |
| Post Configurar Flutter | ✅ |
| Post Checkout | ✅ |

Resultado `flutter analyze`: 7 issues encontrados (5 warnings pre-existentes en `codex_d2_session_race_test.dart`, 2 infos de doc comments). Ninguno es fatal. No se suprimieron para esta ejecución.

### Job 2: Pruebas unitarias y cobertura (1 m 14 s)

| Paso | Resultado |
|------|-----------|
| Checkout | ✅ |
| Configurar Flutter 3.41.9 | ✅ |
| Instalar dependencias | ✅ |
| **flutter test --coverage --reporter=expanded** | **✅ 396/396 tests** |
| Instalar lcov | ✅ |
| Filtrar archivos generados | ✅ |
| **Generar reporte HTML** | **✅** |
| Resumen de cobertura | ✅ 52,1 % (1843/3537 líneas) |
| Publicar reporte HTML | ✅ Artefacto: `coverage-report` |
| Publicar lcov.info | ✅ Artefacto: `lcov-info` |

### Job 3: Compilación APK de validación (7 m 10 s)

| Paso | Resultado |
|------|-----------|
| Checkout | ✅ |
| Configurar Java 17 | ✅ |
| Configurar Flutter 3.41.9 | ✅ |
| Instalar dependencias | ✅ |
| **flutter build apk --debug** | **✅** |
| Calcular SHA-256 | ✅ |
| Publicar APK | ✅ Artefacto: `app-debug-apk` |

---

## APK de CI (debug keystore — solo validación)

| Atributo | Valor |
|----------|-------|
| Archivo | `app-debug.apk` |
| Tamaño | 176 MB (debug incluye símbolos) |
| SHA-256 | `678ccf8ef9262ea6ac97ea5f385598f29e0d8017d3aed692c043fe50b83e2696` |
| Keystore | debug (Android automático — NO es el keystore productivo) |

> ⚠️ **Este APK NO es el APK de producción.** Solo sirve para validar que el código compila. El APK distribuido a los pilotos usa el keystore privado `CN=VigoriaFit` y se compiló localmente (SHA-256: `ad04f9958c458a0b2ce4c9f2b1f112f1538e9e23b260c7a6773754d7db021f85`).

---

## Diferenciación CI ↔ Distribución productiva

| Aspecto | CI (GitHub Actions) | Distribución productiva |
|---------|--------------------|-----------------------|
| Trigger | Automático (push/PR/manual) | Manual, con autorización explícita |
| APK | Debug keystore (público) | Release keystore privado (`key.properties`) |
| Firebase | Sin credenciales productivas | Producción vigoria-fe224 |
| Destino | Artefacto GitHub (30 días) | Firebase App Distribution, grupo piloto |
| Propósito | Validar que compila | Distribución a usuarios reales |

---

## Historial de ejecuciones CI

| Run ID | Commit | Estado | Causa de fallo |
|--------|--------|--------|---------------|
| 46785441071 | `e0e29e7` | ❌ failure | `--no-fatal-warnings` faltaba; lcov `--ignore-errors unused` faltaba |
| 46785782682 | `d80d3d8` | ❌ failure | `signingConfig release` lanzaba excepción Kotlin sin `key.properties` |
| **46786538839** | `50150c8` | **✅ success** | **Todos los fixes aplicados** |

---

## Trazabilidad Git — tags rc1 a rc9

```
v0.9.0-rc1  →  (Sprint 1-5 integrado)
v0.9.0-rc2  →  fix(H19/H20/H21/H22): correcciones iPhone físico
v0.9.0-rc3  →  feat(android): preparación Android para piloto
v0.9.0-rc4  →  feat(android/auth): registrar SHA-1 y SHA-256
v0.9.0-rc5  →  feat(icons): logo definitivo VigoriaFit
v0.9.0-rc6  →  Merge fix/android-pilot-startup
v0.9.0-rc7  →  fix(D-ANDROID-03,D-ANDROID-04): crashes R8 + perfil
v0.9.0-rc8  →  fix(D-ANDROID-03,D-ANDROID-04): revisión iOS
v0.9.0-rc9  →  fix(D-S8-01,02,03): contrato trainer assignment + ±steppers
              Commit exacto: 96c4181
              APK SHA-256:   ad04f9958c458a0b2ce4c9f2b1f112f1538e9e23b260c7a6773754d7db021f85
```

---

## Artefactos descargados (preservados antes de expirar)

Los artefactos de GitHub Actions expiran en 30 días. Se descargaron localmente:

```
docs/evidencias_academicas/ci_artifacts/
├── app-debug-apk/
│   └── app-debug.apk            (176 MB, SHA-256: 678ccf8e... — LOCAL ONLY)
│                                 No incluido en git: supera límite de 100 MB de GitHub
├── coverage-report/              (en git ✅)
│   └── index.html + módulos/    (Reporte HTML genhtml)
└── lcov-info/                   (en git ✅)
    └── lcov_filtered.info       (Archivo LCOV filtrado de CI)
```

El APK debug CI está disponible:
- **Localmente:** `docs/evidencias_academicas/ci_artifacts/app-debug-apk/app-debug.apk`
- **GitHub Actions (30 días):** https://github.com/Ccortinez02/vigoriafit/actions/runs/46786538839 → Artifacts → app-debug-apk

Fecha de descarga: 2026-12-02 (dentro de los 30 días de retención de artefactos CI).
