# VigoriaFit — Prueba aislada de Respaldo y Restauración

**Fecha:** 2026-12-02  
**Ambiente:** Firebase Emulator Suite (Firestore) — datos FICTICIOS  
**Proyecto emulador:** `vigoriafit-test-backup` (NO es `vigoria-fe224`)  
**Código:** `backup_test.js` (scratchpad local, no en repositorio)

---

## Datos de prueba utilizados (ficticios)

```
users/fake-user-001  → {name: "Usuario Prueba 1", goal: "weightLoss", ...}
users/fake-user-002  → {name: "Usuario Prueba 2", goal: "muscleGain", ...}
users/fake-user-003  → {name: "Entrenador Prueba", goal: "general", ...}
groups/fake-group-001 → {name: "Grupo Prueba", trainerId: "fake-user-003", code: "999001"}
groups/fake-group-001/sessions/fake-session-001 → {userId: "fake-user-001", status: "completed"}
groups/fake-group-001/sessions/fake-session-002 → {userId: "fake-user-002", status: "completed"}
```

Total: **6 documentos** en 3 colecciones.

---

## Resultado de la prueba

### Tiempos medidos

| Operación | Tiempo |
|-----------|--------|
| Escritura inicial (batch commit) | 378 ms |
| Backup (snapshot JSON) | 35 ms |
| Simulación de pérdida (delete batch) | 5 ms |
| Restauración (batch set desde snapshot) | 4 ms |
| **Tiempo total del ciclo** | **422 ms (0,4 s)** |

### Verificación de integridad

| Verificación | Resultado |
|-------------|-----------|
| users restaurados: 3/3 | ✅ |
| grupo restaurado | ✅ |
| sesiones restauradas: 2/2 | ✅ |
| **Integridad global** | **✅ PASS** |

### Estado de los datos antes y después de la restauración

```
PRE-BORRADO:   3 users, 1 grupo, 2 sesiones
POST-BORRADO:  0 users, 0 grupos, 0 sesiones
POST-RESTORE:  3 users, 1 grupo, 2 sesiones  ← IGUAL AL ORIGINAL
```

---

## Formato del backup

El backup se almacenó como snapshot JSON:

```json
{
  "users/fake-user-001": {"name": "Usuario Prueba 1", ...},
  "users/fake-user-002": {"name": "Usuario Prueba 2", ...},
  "users/fake-user-003": {"name": "Entrenador Prueba", ...},
  "groups/fake-group-001": {"name": "Grupo Prueba", ...},
  "groups/fake-group-001/sessions/fake-session-001": {...},
  "groups/fake-group-001/sessions/fake-session-002": {...}
}
```

Archivo: `/tmp/vigoriafit_emulator_backup_test/snapshot.json`

---

## Diferencia entre tiempos del emulador y objetivos productivos

| Concepto | Emulador local | Producción (propuesto) |
|----------|---------------|----------------------|
| Escritura de datos | 378 ms | Variable (red + volumen) |
| Backup completo | 35 ms (6 docs) | Horas (export completo vía `firebase firestore:export`) |
| Restauración | 4 ms (6 docs) | Horas (import + indexación) |
| **RPO (punto de recuperación)** | N/A (emulador) | 24 h (propuesto, no probado) |
| **RTO (tiempo de recuperación)** | N/A (emulador) | 2 h (propuesto, no probado) |

> **Declaración:** Los tiempos del emulador local no son representativos del RPO/RTO productivos. La prueba demuestra la **viabilidad técnica** del ciclo backup-restore, no sus tiempos productivos. Los objetivos RPO=24h y RTO=2h son propuestos y requieren una prueba formal con datos y red reales para ser validados.

---

## Estrategia de respaldo productiva propuesta

```bash
# Exportar Firestore producción a Cloud Storage
firebase firestore:export \
  gs://vigoria-fe224.appspot.com/backups/$(date +%Y%m%d_%H%M) \
  --project vigoria-fe224

# Restaurar en emulador (para verificación, sin tocar producción)
firebase firestore:import ./backup_local \
  --project vigoria-fe224
firebase emulators:start --import ./backup_local --project vigoria-fe224
```

**Prerequisito:** Configurar bucket de Cloud Storage en vigoria-fe224 (pendiente).

---

## Estrategia de respaldo de código (implementada)

| Mecanismo | Estado |
|-----------|--------|
| Git + GitHub (commits, branches, PRs) | ✅ Activo |
| Tags `v0.9.0-rc1` a `v0.9.0-rc9` | ✅ 9 tags en remoto |
| `git checkout v0.9.0-rc9` → estado exacto del APK distribuido | ✅ Funcional |
| Recuperación ante pérdida de rama: `git clone` | ✅ Siempre disponible |
