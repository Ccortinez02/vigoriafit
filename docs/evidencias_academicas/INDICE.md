# VigoriaFit — Índice de Evidencias Académicas TIHI84

**Versión de referencia:** 1.6.2 (rc9, commit `96c4181`, tag `v0.9.0-rc9`)  
**Fecha de cierre:** 2026-12-01  
**Repositorio:** https://github.com/Ccortinez02/vigoriafit  

---

## Estructura de carpetas

```
docs/evidencias_academicas/
├── INDICE.md                          ← este archivo
├── INFORME_TECNICO.md                 ← informe consolidado (resumen general)
│
├── ci/
│   └── CI_PIPELINE_EVIDENCE.md        ← evidencia CI/CD GitHub Actions
│
├── ci_artifacts/                      ← artefactos descargados de GitHub Actions
│   ├── app-debug-apk/
│   │   └── app-debug.apk              ← APK de validación CI (debug keystore)
│   ├── coverage-report/
│   │   └── index.html                 ← reporte HTML cobertura generado en CI
│   └── lcov-info/
│       └── lcov_filtered.info         ← archivo LCOV filtrado
│
├── coverage/                          ← reporte HTML cobertura generado localmente
│   └── index.html                     ← abrir en navegador
│
├── kpi/
│   └── KPI_MEDICIONES.md              ← KPI medidos y pendientes
│
├── backup/
│   └── BACKUP_RESTORE_TEST.md         ← prueba aislada backup/restore emulador
│
└── matrices/
    └── MATRIZ_PRUEBAS.md              ← matriz consolidada de pruebas S1-rc9
```

---

## Mapa evidencia → archivo

| Evidencia requerida | Archivo | Estado |
|--------------------|---------|--------|
| **CI/CD — workflow YAML** | `.github/workflows/ci.yml` | ✅ |
| **CI/CD — run exitoso (ID, fecha, duración, jobs)** | `ci/CI_PIPELINE_EVIDENCE.md` | ✅ |
| **CI/CD — URL del run** | https://github.com/Ccortinez02/vigoriafit/actions/runs/46786538839 | ✅ |
| **CI/CD — historial de ejecuciones (3 runs)** | `ci/CI_PIPELINE_EVIDENCE.md` → sección historial | ✅ |
| **CI/CD — APK debug descargado** | `ci_artifacts/app-debug-apk/app-debug.apk` | ✅ |
| **CI/CD — diferenciación CI ↔ distribución** | `ci/CI_PIPELINE_EVIDENCE.md` → tabla comparativa | ✅ |
| **Cobertura — lcov.info (CI)** | `ci_artifacts/lcov-info/lcov_filtered.info` | ✅ |
| **Cobertura — reporte HTML (CI)** | `ci_artifacts/coverage-report/index.html` | ✅ |
| **Cobertura — reporte HTML (local)** | `coverage/index.html` | ✅ |
| **Cobertura — cifras globales y por módulo** | `kpi/KPI_MEDICIONES.md` → sección 1.3 | ✅ |
| **Cobertura — RNF06 brecha documentada** | `kpi/KPI_MEDICIONES.md` → análisis brecha | ✅ |
| **Matriz de pruebas S1–rc9** | `matrices/MATRIZ_PRUEBAS.md` | ✅ |
| **Aclaración suites (47 ⊂ 396)** | `matrices/MATRIZ_PRUEBAS.md` → sección inicial | ✅ |
| **Suites Firestore Rules / CF separadas** | `matrices/MATRIZ_PRUEBAS.md` → Sprint 8 | ✅ |
| **KPI medidos (Firestore latencia)** | `kpi/KPI_MEDICIONES.md` → sección 1.1 | ✅ |
| **KPI pendientes declarados** | `kpi/KPI_MEDICIONES.md` → sección 2 | ✅ |
| **Backup/restore — prueba aislada emulador** | `backup/BACKUP_RESTORE_TEST.md` | ✅ |
| **Backup/restore — tiempos reales** | `backup/BACKUP_RESTORE_TEST.md` → tabla tiempos | ✅ |
| **Backup/restore — diferencia emulador vs RPO/RTO** | `backup/BACKUP_RESTORE_TEST.md` → tabla final | ✅ |
| **APK firmado rc9 — SHA-256** | `ci/CI_PIPELINE_EVIDENCE.md` → sección APK producción | ✅ |
| **APK firmado rc9 — firma** | `INFORME_TECNICO.md` → sección 3 | ✅ |
| **Distribución Firebase App Distribution** | `INFORME_TECNICO.md` → sección 3 | ✅ |
| **Trazabilidad Git (tags rc1–rc9)** | `ci/CI_PIPELINE_EVIDENCE.md` → sección trazabilidad | ✅ |

---

## Evidencias parciales o pendientes

| Evidencia | Estado | Notas |
|-----------|--------|-------|
| Cold start Android (medición real) | ⚠️ Propuesta sin medir | Ver `kpi/KPI_MEDICIONES.md` → sección 3 |
| Latencia Firestore en cliente Flutter | ⚠️ Medida a nivel Node.js (proxy) | No incluye overhead Flutter/Dart |
| Tiempo respuesta Gemini | ⚠️ Medido informalmente (S7) | Sin registro formal |
| Suite Firestore Rules aislada | ⚠️ Integrada en integration tests | No hay suite independiente |
| Capturas de pantalla del app (funcional) | ⚠️ Capturas manuales del E2E | No digitalizadas en este informe |
| Firebase Crashlytics tasa de crash | ❌ No activo en rc9 | Pendiente activación post-defensa |
| Export de Firestore producción | ❌ No ejecutado | Ver propuesta en `backup/BACKUP_RESTORE_TEST.md` |

---

## Referencias externas

| Recurso | URL |
|---------|-----|
| Repositorio GitHub | https://github.com/Ccortinez02/vigoriafit |
| GitHub Actions runs | https://github.com/Ccortinez02/vigoriafit/actions |
| Run exitoso 46786538839 | https://github.com/Ccortinez02/vigoriafit/actions/runs/46786538839 |
| Firebase App Distribution rc9 | https://console.firebase.google.com/project/vigoria-fe224/appdistribution/app/android:com.vigoriafit.vigoriafit/releases/72ltn1nbs6lbg |
| Tag v0.9.0-rc9 | https://github.com/Ccortinez02/vigoriafit/releases/tag/v0.9.0-rc9 |
