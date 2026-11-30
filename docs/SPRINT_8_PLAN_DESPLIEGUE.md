# Sprint 8 — Plan de Despliegue

**Fecha:** 2026-11-30  
**Estado:** PENDIENTE DE AUTORIZACIÓN  
**Redactor:** ccortinez@soluciones.cl

> **IMPORTANTE:** Este documento describe el procedimiento que Codex deberá revisar y ejecutar.  
> No ejecutar sin autorización explícita. Ninguna acción de este plan ha sido ejecutada.

---

## Prerequisitos

| Prerequisito | Estado |
|-------------|--------|
| Proyecto Firebase `vigoria-fe224` en plan Blaze | Pendiente — ver sección 1 |
| Firebase CLI instalada y autenticada | Disponible localmente |
| Android SDK instalado | No disponible en esta máquina |
| Cuenta Apple Developer | Pendiente |
| Emuladores verificados: 390/390 unit, 9/9 S8 integration, 67/67 rules, 16/16 CF | ✅ Verificado 2026-11-30 |

---

## 1. Facturación: qué requiere Blaze y qué no

Según [documentación oficial de Firebase](https://firebase.google.com/pricing):

| Servicio | Plan Spark (gratuito) | Plan Blaze (requiere) |
|----------|----------------------|----------------------|
| Firestore | ✅ hasta 1 GB almacenamiento, 50K lecturas/día | Blaze para superar límites |
| Firebase Auth | ✅ sin límite de usuarios | ✅ funciona en Spark |
| Cloud Functions | ❌ **Requiere Blaze** (funciones de segunda generación) | Necesario para deploy |
| Firebase App Distribution | ✅ gratuito | No requiere Blaze |
| TestFlight (iOS) | Requiere Apple Developer ($99/año) | No relacionado con Blaze |

**Conclusión:** Cloud Functions es el único componente que requiere Blaze. Auth, Firestore Rules e Indexes pueden desplegarse en plan Spark.

**Alertas presupuestarias vs límites de gasto:**
- Una alerta presupuestaria ($5 USD) NOTIFICA pero NO detiene el consumo.
- Para límite efectivo de gasto, usar "Billing budgets" con acción "Disable billing" en Google Cloud Console.
- Recomendado: configurar ambos — alerta a $5 USD y límite efectivo a $10 USD.

---

## 2. Verificación de APIs e IAM

```bash
# Verificar APIs habilitadas
gcloud services list --enabled --project vigoria-fe224 | grep -E "cloudfunctions|firestore|identitytoolkit"

# Permisos mínimos necesarios para deploy:
#   Firebase Admin role (roles/firebase.admin) — EVITAR Editor o Owner para operaciones de deploy rutinarias
#   Para CI/CD: usar Service Account con roles mínimos:
#     - roles/firebaserules.admin (para reglas)
#     - roles/cloudfunctions.developer (para functions)
#     - roles/datastore.owner (para indexes)
#
# NO solicitar roles/editor ni roles/owner para deploy de producción.
# Principio de mínimo privilegio.
```

---

## 3. Orden de Despliegue Compatible

El orden importa para evitar ventanas de inconsistencia entre Rules, Functions y cliente:

```
Orden recomendado:
  1. Firestore Indexes (pueden tardar minutos en construirse — no bloquean tráfico)
  2. Firestore Rules (protegen las colecciones existentes)
  3. Cloud Functions (nuevas CFs dependen de que las reglas ya estén activas)
  4. Distribución de la nueva build a testers (clientes que usan las nuevas CFs)

NO desplegar:
  - Functions antes que Rules (ventana sin protección)
  - Build antes que Functions (el cliente llamaría CFs no desplegadas)
```

---

## 4. Despliegue de Firestore Rules

### 4.1 Verificación previa (ya ejecutada 2026-11-30)

```bash
# Tests de reglas contra emulador (67/67 PASS el 2026-11-30)
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  firebase emulators:start --project demo-vigoriafit --only auth,firestore &
node --test --test-concurrency=1 test/firestore/*.test.cjs
# Resultado: 38/38 access.test.cjs + 29/29 workout_sessions.test.cjs = 67/67 PASS
```

### 4.2 Despliegue

```bash
# Verificar sintaxis antes del deploy
firebase deploy --only firestore:rules --project vigoria-fe224 --dry-run

# Despliegue real (no requiere Blaze)
firebase deploy --only firestore:rules --project vigoria-fe224
```

### 4.3 Rollback

```bash
# Firebase guarda historial de versiones de reglas.
# Revertir desde Firebase Console → Firestore → Rules → historial de versiones.
# NO usar 'firebase functions:delete' para revertir reglas — son independientes.
```

---

## 5. Despliegue de Firestore Indexes

```bash
# Revisar indexes requeridos (ya están en firestore.indexes.json)
cat firestore.indexes.json

# Desplegar indexes (pueden tardar 5-10 minutos; operación no destructiva)
firebase deploy --only firestore:indexes --project vigoria-fe224
```

**Indexes requeridos por Sprint 8:**
- `collectionGroup("completions").where("userId","==",uid)` — collection group index
- `collectionGroup("members").where("userId","==",uid)` — collection group index

---

## 6. Despliegue de Cloud Functions

### 6.1 Build y verificación

```bash
cd functions
npm install
npm run build  # tsc → dist/

# Verificar que el build compile sin errores
ls dist/index.js
```

### 6.2 Tests pre-deploy (ya ejecutados 2026-11-30)

```bash
# CF HTTP tests: 10/10 PASS el 2026-11-30
node --test test/cf_http.test.cjs

# CF delete tests: 6/6 PASS el 2026-11-30
node --test test/cf_delete.test.cjs
```

### 6.3 Despliegue

```bash
# Solo funciones del Sprint 8 (mínimo privilegio)
firebase deploy \
  --only functions:deleteUserAccount,functions:createAssignment,functions:validateAssignment,functions:onUserDeleted \
  --project vigoria-fe224
```

### 6.4 Validación post-despliegue

```bash
# Verificar que las funciones están activas
firebase functions:list --project vigoria-fe224
```

### 6.5 Rollback

```bash
# Si hay fallo crítico en una función específica, redesplegar versión anterior
# (identificar el commit anterior con 'git log --oneline') y redesplegar ese commit.
# EVITAR 'firebase functions:delete' si hay tráfico activo — primero redirigir o hacer rollback de Rules.
# Si el rollback es urgente y no hay versión anterior disponible:
firebase functions:delete deleteUserAccount createAssignment --project vigoria-fe224 --force
```

---

## 7. Asignación de Rol de Entrenador

```bash
# Asignar claim trainer a un usuario específico (UID conocido)
# Script usa Admin SDK — solo contra el proyecto real con service account
node scripts/admin_trainer_role.js --set <uid> --project vigoria-fe224

# Verificar
node scripts/admin_trainer_role.js --get <uid> --project vigoria-fe224

# Revocar
node scripts/admin_trainer_role.js --remove <uid> --project vigoria-fe224
```

> El cliente requiere cerrar y volver a abrir sesión (o esperar la expiración del token) para que el nuevo claim sea efectivo. No depender del caché del token anterior.

---

## 8. App Check

### 8.1 Estado actual

| Servicio | Debug provider (dev) | App Attest (iOS release) | Enforcement |
|----------|---------------------|--------------------------|-------------|
| Firestore | Configurado | Configurado en info.plist | **Sin enforcement** |
| Auth | Configurado | Configurado | **Sin enforcement** |
| Cloud Functions | `enforceAppCheck: false` en cada CF | — | **Sin enforcement** |

### 8.2 Activación gradual (SOLO con verificación previa)

> **ADVERTENCIA:** Activar enforcement sin verificar que todos los clientes envían tokens válidos bloqueará usuarios legítimos incluyendo los actuales.

```
Proceso recomendado (gradual):
  1. Habilitar modo "monitor" en Firebase Console (observa sin bloquear)
  2. Distribuir build de release a grupo de testers (TestFlight / App Distribution)
  3. Revisar logs en Firebase Console → App Check → Requests durante 48h
  4. Confirmar que % de requests válidas es >99%
  5. Solo entonces activar enforcement completo
  6. Mantener Debug provider activo para builds de desarrollo (no afecta producción)
```

**Dependencia:** App Check enforcement efectivo requiere que la build de release ya esté distribuida y testers confirmen que la app funciona correctamente.

---

## 9. Build y Distribución

### 9.1 iOS (TestFlight)

**Dependencias:**
- Xcode instalado (disponible en Mac de desarrollo)
- Cuenta Apple Developer activa ($99/año)
- Provisioning profiles actualizados para `vigoria-fe224`

```bash
# Build IPA
flutter build ipa --export-method development --dart-define=USE_EMULATOR=false

# Distribución via Firebase App Distribution (alternativa a TestFlight)
firebase appdistribution:distribute build/ios/ipa/*.ipa \
  --app 1:1092988210930:ios:XXXXXXXXXXXXXXXX \
  --groups "piloto" \
  --release-notes "Sprint 8: coach IA, scanner, eliminación de cuenta, seguridad entrenadores"
```

### 9.2 Android (APK debug)

**Dependencia:** Android SDK instalado en la máquina de CI/CD (NO disponible en la máquina actual).

```bash
# Requiere Android SDK — ejecutar en entorno CI/CD con SDK configurado
flutter build apk --debug --dart-define=USE_EMULATOR=false

# Distribución
firebase appdistribution:distribute build/app/outputs/flutter-apk/app-debug.apk \
  --app 1:1092988210930:android:3cea818f005aecff8e4a6b \
  --groups "piloto" \
  --release-notes "Sprint 8: coach IA, scanner, eliminación de cuenta, seguridad entrenadores"
```

---

## 10. Backfill de Membresías Históricas

### Contexto
Los usuarios que se unieron a grupos ANTES de que se implementara `userGroupMemberships/{uid}` no tienen el índice de membresías. La CF de eliminación usa este índice para limpiar membresías históricas sin campo `userId`. Sin el backfill, esas membresías históricas quedarán como residuos post-eliminación.

### 10.1 Script ejecutable de backfill

Este script está listo para ejecutarse contra el emulador (dry run) o contra producción (con autorización).

```javascript
// scripts/backfill_memberships.js
// Ejecutar con: node scripts/backfill_memberships.js --dry-run
//               node scripts/backfill_memberships.js --run (requiere autorización)
'use strict';
const { initializeApp, cert } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');

const DRY_RUN = process.argv.includes('--dry-run');
const BATCH_SIZE = 400;

async function runBackfill() {
  const db = getFirestore();
  const groups = await db.collection('groups').get();
  const toBackfill = [];

  for (const group of groups.docs) {
    const members = await group.ref.collection('members').get();
    for (const member of members.docs) {
      const uid = member.id;
      const indexRef = db.collection('userGroupMemberships').doc(uid);
      const indexSnap = await indexRef.get();
      const existing = indexSnap.exists ? (indexSnap.data().groupIds || []) : [];
      if (!existing.includes(group.id)) {
        toBackfill.push({ uid, groupId: group.id });
      }
    }
  }

  console.log(`Membresías sin índice: ${toBackfill.length}`);
  if (DRY_RUN) {
    console.log(JSON.stringify(toBackfill.slice(0, 10), null, 2));
    if (toBackfill.length > 10) console.log(`... y ${toBackfill.length - 10} más`);
    console.log('[DRY RUN] No se realizaron escrituras.');
    return;
  }

  // Backfill real (idempotente — usa arrayUnion)
  for (let i = 0; i < toBackfill.length; i += BATCH_SIZE) {
    const batch = db.batch();
    toBackfill.slice(i, i + BATCH_SIZE).forEach(({ uid, groupId }) => {
      const ref = db.collection('userGroupMemberships').doc(uid);
      batch.set(ref, {
        groupIds: FieldValue.arrayUnion(groupId),
        updatedAt: FieldValue.serverTimestamp(),
      }, { merge: true });
    });
    await batch.commit();
    console.log(`Procesados ${Math.min(i + BATCH_SIZE, toBackfill.length)} / ${toBackfill.length}`);
  }
  console.log('Backfill completado.');
}

runBackfill().catch(console.error);
```

### 10.2 Procedimiento

```bash
# Paso 1: Dry run contra emulador (verificar sin riesgo)
FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 node scripts/backfill_memberships.js --dry-run

# Paso 2: Revisión manual del output

# Paso 3 (solo con autorización): Backfill real
# GOOGLE_APPLICATION_CREDENTIALS=path/to/service-account.json \
# node scripts/backfill_memberships.js --run
```

**Idempotencia garantizada:** `arrayUnion` no duplica valores, puede re-ejecutarse sin riesgo.

**Prerequisito para piloto:** El backfill debe ejecutarse ANTES de que un entrenador del piloto elimine su cuenta, o las membresías anteriores a la implementación quedarán como residuos.

---

## 11. Separación: Aceptación Técnica vs Piloto

| Fase | Contenido | Prerequisito |
|------|-----------|--------------|
| Aceptación técnica | Deploy Rules + Functions, smoke test create/delete account | Blaze activado |
| Distribución alpha | Build iOS/Android para testers (5-10 personas) | Builds generados |
| Piloto | ≥15 participantes, métricas de adherencia, flujo entrenador/alumno | Distribución alpha aprobada |

Estas fases son secuenciales — no iniciar el piloto sin que los 2 primeros pasos estén aprobados.

---

## 12. Validación Post-Despliegue

| Verificación | Acción | Esperado |
|-------------|--------|---------|
| Reglas Firestore activas | Console → Firestore → Rules | Hash = commit definitivo |
| Cloud Functions activas | `firebase functions:list` | 4 funciones listadas |
| createAssignment funcionando | Smoke test con cuenta trainer real | Asignación creada sin error |
| deleteUserAccount funcionando | Eliminar cuenta de prueba | Cuenta y datos eliminados |
| Backfill completado | `node scripts/backfill_memberships.js --dry-run` | 0 membresías sin índice |
| App Check tokens | Console → App Check → Requests | Sin rechazos en 48h |

---

## 13. Procedimiento de Rollback Completo

1. **Revertir Firestore Rules:** usar historial de versiones desde Console (NO eliminar funciones)
2. **Si Functions fallan:** redesplegar commit anterior con `firebase deploy --only functions:...`
3. **Backfill accidental:** backfill es idempotente — no hay rollback necesario
4. **Si hay inconsistencia Rules/Functions:** priorizar Rules más restrictivas hasta que Functions estén sincronizadas
5. **Notificar usuarios activos** si hay impacto visible (error en app)

---

*Este plan no ha sido ejecutado. Requiere autorización del propietario del proyecto.*  
*Preparado para Codex — 2026-11-30.*
