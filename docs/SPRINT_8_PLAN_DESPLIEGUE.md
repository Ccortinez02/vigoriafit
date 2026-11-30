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
| Proyecto Firebase `vigoria-fe224` en plan Blaze (facturación activa) | Pendiente |
| Cuenta con permisos Owner o Editor en el proyecto | Pendiente |
| Firebase CLI instalada y autenticada | Disponible localmente |
| Android SDK instalado | No disponible en esta máquina |
| Cuenta Apple Developer | Pendiente |
| Emuladores verificados localmente (todos los tests pasan) | 384/384 unit; CF/Rules pendientes |

---

## 1. Habilitación de Facturación

> Requerida para Cloud Functions, Firestore indexación avanzada y Firebase App Distribution.

**Acción:** Activar plan Blaze en Firebase Console → `vigoria-fe224` → Usage and billing.

**Costo estimado:**
- Cloud Functions: gratuito hasta 2M invocaciones/mes + 400K GB-segundos/mes
- Firestore: gratuito hasta 1GB almacenamiento + 50K lecturas/día
- Recomendado: configurar alertas de presupuesto en $5 USD

---

## 2. Verificación de APIs e IAM

```bash
# Verificar APIs habilitadas (requiere gcloud CLI)
gcloud services list --enabled --project vigoria-fe224 | grep -E "cloudfunctions|firestore|identitytoolkit"

# Permisos necesarios para deploy de Functions:
#   - cloudfunctions.functions.create
#   - cloudfunctions.functions.update
#   - iam.serviceAccounts.actAs
# Rol recomendado: Firebase Admin (roles/firebase.admin)
```

---

## 3. Despliegue de Firestore Rules

### 3.1 Verificación previa

```bash
# Confirmar que las reglas locales están en el commit definitivo
git log --oneline -1 firestore.rules

# Ejecutar tests de reglas contra emulador (67/67 esperados)
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  firebase emulators:start --project demo-vigoriafit --only auth,firestore &
node --test --test-concurrency=1 test/firestore/*.test.cjs
```

### 3.2 Despliegue

```bash
# Dry run (verificar sintaxis)
firebase deploy --only firestore:rules --project vigoria-fe224 --dry-run

# Despliegue real
firebase deploy --only firestore:rules --project vigoria-fe224
```

### 3.3 Validación post-despliegue

- Verificar en Firebase Console → Firestore → Rules que la versión desplegada coincide con `firestore.rules`
- Confirmar hash del archivo desplegado con el commit definitivo

### 3.4 Rollback

```bash
# Si hay regresión: volver a la versión anterior desde Firebase Console
# → Firestore → Rules → historial de versiones
```

---

## 4. Despliegue de Firestore Indexes

```bash
# Revisar si firestore.indexes.json requiere índices nuevos para Sprint 8
cat firestore.indexes.json

# Desplegar índices (pueden tardar varios minutos en construirse)
firebase deploy --only firestore:indexes --project vigoria-fe224
```

**Índices requeridos por Sprint 8:**
- `groups.where("trainerId","==",uid)` — índice simple, generalmente automático
- `collectionGroup("completions").where("userId","==",uid)` — índice de collection group requerido
- `collectionGroup("members").where("userId","==",uid)` — índice de collection group requerido

---

## 5. Despliegue de Cloud Functions

### 5.1 Build y verificación

```bash
cd functions
npm install
npm run build  # tsc → dist/

# Verificar que el build compile sin errores
ls dist/index.js
```

### 5.2 Tests contra emulador (pre-deploy)

```bash
# Terminal 1: emuladores
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
  firebase emulators:start --project demo-vigoriafit --only auth,firestore,functions

# Terminal 2: tests CF
node --test test/cf_http.test.cjs    # 10 tests esperados
node --test test/cf_delete.test.cjs  # 6 tests esperados
```

### 5.3 Despliegue

```bash
# Solo funciones del Sprint 8
firebase deploy \
  --only functions:deleteUserAccount,functions:createAssignment,functions:validateAssignment,functions:onUserDeleted \
  --project vigoria-fe224
```

### 5.4 Validación post-despliegue

```bash
# Verificar que las funciones están activas
firebase functions:list --project vigoria-fe224

# Test smoke de createAssignment (con cuenta de prueba real)
# Requiere idToken válido de una cuenta con claim trainer
```

### 5.5 Rollback

```bash
# Si hay fallo crítico:
firebase functions:delete deleteUserAccount createAssignment validateAssignment onUserDeleted \
  --project vigoria-fe224 --force
# O redeployar versión anterior desde Firebase Console → Functions
```

---

## 6. Asignación de Rol de Entrenador

```bash
# Asignar claim trainer a un usuario específico (UID conocido)
node scripts/admin_trainer_role.js --set <uid> --project vigoria-fe224

# Verificar
node scripts/admin_trainer_role.js --get <uid> --project vigoria-fe224

# Revocar
node scripts/admin_trainer_role.js --remove <uid> --project vigoria-fe224
```

> El script usa Admin SDK con service account. No habilitar en cliente.  
> Documentar qué UIDs se convierten en entrenadores del piloto.

---

## 7. App Check

### 7.1 Configuración actual

| Servicio | Debug provider (dev) | App Attest (iOS release) | Enforcement |
|----------|---------------------|--------------------------|-------------|
| Firestore | Configurado | Configurado en info.plist | **Sin enforcement** |
| Auth | Configurado | Configurado | **Sin enforcement** |
| Cloud Functions | `enforceAppCheck: false` en cada CF | — | **Sin enforcement** |

### 7.2 Activación de enforcement (SOLO con validación previa)

> **ADVERTENCIA:** Activar enforcement sin verificar que todos los clientes envían tokens válidos bloqueará usuarios legítimos.

```
Checklist antes de activar enforcement:
  [ ] Confirmar que build de iOS envía App Attest token válido
  [ ] Confirmar que build de Android envía Play Integrity token válido
  [ ] Habilitar enforcement en modo "monitor" primero (Firebase Console)
  [ ] Revisar logs de tokens rechazados durante 48h
  [ ] Solo entonces habilitar enforcement completo
```

---

## 8. Build y Distribución

### 8.1 iOS (TestFlight)

```bash
# Requisitos: Xcode, cuenta Apple Developer, provisioning profiles
flutter build ipa --export-method development --dart-define=USE_EMULATOR=false

# Distribución via TestFlight (requiere certificados)
# Alternativa: App Distribution
firebase appdistribution:distribute build/ios/ipa/*.ipa \
  --app 1:1092988210930:ios:XXXXXXXXXXXXXXXX \
  --groups "piloto" \
  --release-notes "Sprint 8: coach IA, scanner, eliminación de cuenta"
```

### 8.2 Android (APK debug)

```bash
# Requiere Android SDK instalado en la máquina de CI/CD
flutter build apk --debug --dart-define=USE_EMULATOR=false

# Distribución via App Distribution
firebase appdistribution:distribute build/app/outputs/flutter-apk/app-debug.apk \
  --app 1:1092988210930:android:3cea818f005aecff8e4a6b \
  --groups "piloto" \
  --release-notes "Sprint 8: coach IA, scanner, eliminación de cuenta"
```

---

## 9. Backfill de Membresías Históricas

> Para usuarios existentes que se unieron a grupos antes de que se implementara `userGroupMemberships/{uid}`.

### 9.1 Dry run obligatorio

```javascript
// Script local (NO ejecutar sin autorización)
// Identifica membresías sin índice en userGroupMemberships
const { initializeApp, cert } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');

async function dryRunBackfill() {
  const db = getFirestore();
  const groups = await db.collection('groups').get();
  const toBackfill = [];

  for (const group of groups.docs) {
    const members = await group.ref.collection('members').get();
    for (const member of members.docs) {
      const uid = member.id;
      const indexRef = db.collection('userGroupMemberships').doc(uid);
      const indexSnap = await indexRef.get();
      const existing = indexSnap.exists ? indexSnap.data().groupIds : [];
      if (!existing.includes(group.id)) {
        toBackfill.push({ uid, groupId: group.id });
      }
    }
  }

  console.log(`Membresías sin índice encontradas: ${toBackfill.length}`);
  console.log(JSON.stringify(toBackfill, null, 2));
  return toBackfill;
}
```

### 9.2 Backfill real (solo con autorización)

```javascript
// Ejecutar DESPUÉS del dry run y revisión manual
// Idempotente: usa arrayUnion para no duplicar
async function runBackfill(toBackfill) {
  const db = getFirestore();
  const BATCH_SIZE = 400;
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
}
```

---

## 10. Validación Post-Despliegue

| Verificación | Comando/Acción | Esperado |
|-------------|----------------|---------|
| Reglas Firestore | Console → Firestore → Rules | Hash = commit definitivo |
| Cloud Functions activas | `firebase functions:list` | 4 funciones listadas |
| createAssignment funcionando | Test smoke con trainer real | Asignación creada sin error |
| deleteUserAccount funcionando | Eliminar cuenta de prueba | Cuenta y datos eliminados |
| App Check tokens | Console → App Check → Requests | Sin rechazos en 48h |
| Eliminar recursos sintéticos | Limpiar cuentas de piloto-prueba | 0 datos residuales |

---

## 11. Procedimiento de Rollback Completo

1. **Revertir Firestore Rules:** Usar versión anterior desde Console
2. **Deshabilitar Functions:** `firebase functions:delete ...`
3. **Revertir código:** `git revert` o `git checkout` a commit anterior
4. **Notificar usuarios activos** si hay impacto en producción

---

*Este plan no ha sido ejecutado. Requiere autorización del propietario del proyecto.*  
*Preparado para Codex — 2026-11-30.*
