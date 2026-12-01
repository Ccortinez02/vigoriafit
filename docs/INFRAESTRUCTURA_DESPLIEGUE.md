# Plan de Infraestructura — VigoriaFit
**Preparado:** 2026-12-01  
**Estado:** Instrucciones definitivas para despliegue productivo. No ejecutar sin autorización.

---

## Principios

- Ningún paso ejecutado sin autorización explícita del equipo
- Siempre en orden: Blaze → IAM → APIs → Functions → Rules → Índices → App Check → Backfill → Builds → Distribución → Piloto
- Cada paso es reversible o verificable antes del siguiente

---

## 1. Blaze — Activación del plan de pago

**Propósito:** Habilitar Cloud Functions, Firebase AI Logic en producción, y cuotas superiores.

```
Consola Firebase → vigoria-fe224 → Configuración → Uso y facturación → Cambiar plan → Blaze
```

**Antes de activar:**
- Configurar presupuesto de alerta en GCP Billing (recomendado: $10/mes para piloto)
- Verificar que la cuenta de facturación GCP tiene método de pago válido
- Estimar costes: Firebase AI Logic (Gemini Developer API) es gratuito en Spark; en Blaze se cobra solo el exceso de cuota

**Qué cambia:**
- Cloud Functions desplegables
- Storage ilimitado (en lugar de 1GB Spark)
- Firebase AI Logic mantiene cuota gratuita generosa con Gemini Developer API

---

## 2. Permisos IAM mínimos

**Principio de mínimo privilegio — no dar más permisos de los necesarios.**

Para las Cloud Functions necesitan estas SA (Service Accounts) con roles específicos:

```bash
# SA de las Cloud Functions (auto-creada por Firebase):
PROJECT_ID=vigoria-fe224
SA="vigoria-fe224@appspot.gserviceaccount.com"

# Rol para Firebase Admin SDK (leer/escribir Firestore + Auth):
gcloud projects add-iam-policy-binding $PROJECT_ID \
  --member="serviceAccount:$SA" \
  --role="roles/firebase.admin"

# NO otorgar roles/owner ni roles/editor
```

**Para backfill (ejecución manual única):**
- Mismo SA o cuenta personal con `roles/datastore.user` sobre el proyecto

---

## 3. APIs a habilitar

```bash
PROJECT_ID=vigoria-fe224

# Cloud Functions (si no está ya habilitada):
gcloud services enable cloudfunctions.googleapis.com --project=$PROJECT_ID

# Firebase AI Logic ya usa la API de Gemini Developer — no requiere habilitación manual:
# generativelanguage.googleapis.com (auto-habilitada con Firebase AI Logic)

# App Check (ya disponible con Firebase, no requiere API adicional)
```

---

## 4. Cloud Functions

**Archivo:** `functions/index.js`  
**Funciones:** `createAssignment`, `deleteUserAccount`

```bash
cd functions
npm install

# Deploy:
firebase deploy --only functions --project vigoria-fe224

# Verificar después:
firebase functions:list --project vigoria-fe224
```

**Notas:**
- `deleteUserAccount`: requiere que el usuario esté autenticado (Firebase Auth token)
- `createAssignment`: requiere claim `trainer:true` en el token
- **No ejecutar con credenciales QA en producción**
- El emulador local ya validó: 16/16 tests PASS

---

## 5. Firestore Rules

**Archivo:** `firestore.rules`  
**Validación:** 67/67 tests PASS (emulador local)

```bash
# Deploy rules:
firebase deploy --only firestore:rules --project vigoria-fe224
```

**Cambios clave en las reglas actuales:**
- `notDeleting`: bloquea escrituras cuando `deletionInProgress: true`
- `trainerOwnClients`: entrenadores solo pueden leer sus propios alumnos
- `weightHistory`: solo el propietario lee/escribe su propio historial

**Verificar después:**
```bash
firebase firestore:get users/uid-prueba --project vigoria-fe224
```

---

## 6. Índices Firestore

**Archivo:** `firestore.indexes.json`

```bash
firebase deploy --only firestore:indexes --project vigoria-fe224
```

**Índices requeridos:**
- `users/{uid}/workout_sessions` → `date ASC` (consulta de sesiones indexada)
- `assignments` → `trainerUid ASC, createdAt DESC`

Verificar en Consola Firestore → Índices que todos estén en estado `Enabled` (puede tardar 1-5 min).

---

## 7. Backfill de membresías

**Script:** `scripts/backfill_memberships.js`  
**Validación emulador:** Dry-run OK, escritura OK, idempotencia OK (2026-12-01)

```bash
# Paso 1: Dry-run obligatorio primero
node scripts/backfill_memberships.js --project=vigoria-fe224

# Revisión del output — verificar que los registros "para escribir" son correctos

# Paso 2: Escritura real (solo con autorización)
node scripts/backfill_memberships.js --project=vigoria-fe224 --no-dry-run

# Paso 3: Verificar idempotencia
node scripts/backfill_memberships.js --project=vigoria-fe224 --no-dry-run
# Esperado: "Para escribir: 0 registros"
```

**IMPORTANTE:** El script usa FIRESTORE_EMULATOR_HOST si está definida. Para producción, asegurarse de que esa variable NO está definida en el entorno.

---

## 8. App Check

**Estado actual:** No activado (desarrollo usa reglas sin App Check enforcement).

**Para piloto:**
```
Consola Firebase → vigoria-fe224 → App Check → Registrar app
  → iOS: DeviceCheck provider (requiere App ID en Apple Developer)
  → Android: Play Integrity provider
```

**Pasos:**
1. Registrar app iOS con DeviceCheck
2. Registrar app Android con Play Integrity
3. Activar enforcement en Firestore (gradual: primero en modo log-only)
4. Activar enforcement en Cloud Functions

**No activar hasta tener builds de producción firmados** — el emulador y los builds de debug no pasan App Check.

---

## 9. Builds iOS y Android

### iOS

```bash
cd ios
# Configurar signing en Xcode:
# - Team: cuenta Apple Developer
# - Bundle ID: com.vigoriafit.vigoriafit
# - Provisioning: Automatic (Development) → Distribution (Release)

# Build Release:
flutter build ios --release

# Archivo para App Store:
# Xcode → Product → Archive → Distribute App
```

### Android

```bash
# Configurar keystore:
keytool -genkey -v -keystore ~/vigoriafit.jks -keyAlias vigoriafit -keyalg RSA -keysize 2048 -validity 10000

# En android/key.properties:
storePassword=...
keyPassword=...
keyAlias=vigoriafit
storeFile=/ruta/vigoriafit.jks

# Build Release AAB:
flutter build appbundle --release
```

---

## 10. Distribución y Piloto

**Herramienta:** Firebase App Distribution (iOS) o Google Play Internal Testing (Android)

### iOS

```bash
firebase appdistribution:distribute build/ios/ipa/vigoriafit.ipa \
  --app 1:XXXXXXXXXX:ios:XXXXXXXXXX \
  --groups "piloto" \
  --project vigoria-fe224
```

### Android

```bash
firebase appdistribution:distribute build/app/outputs/bundle/release/app-release.aab \
  --app 1:XXXXXXXXXX:android:XXXXXXXXXX \
  --groups "piloto" \
  --project vigoria-fe224
```

**Grupo "piloto":** crear en Consola Firebase App Distribution, agregar emails de testers.

---

## Checklist de despliegue

```
[ ] Blaze activado con alerta de presupuesto
[ ] IAM: SA de Functions tiene roles/firebase.admin
[ ] APIs habilitadas (cloudfunctions.googleapis.com)
[ ] Cloud Functions deployed: createAssignment, deleteUserAccount
[ ] Firestore Rules deployed — verificar reglas activas en consola
[ ] Firestore Indexes deployed — estado Enabled
[ ] Backfill ejecutado (dry-run primero, escritura real, idempotencia verificada)
[ ] App Check registrado (modo log-only primero)
[ ] Build iOS Release firmado
[ ] Build Android Release firmado (keystore seguro)
[ ] Distribución piloto: testers invitados, builds disponibles
[ ] Verificación post-deploy: 3 flujos críticos en dispositivo real
    - Registro + primer peso
    - Modo offline + sincronización
    - Aislamiento entre cuentas
```

---

## Restricciones de seguridad

- No exponer credenciales en Git ni en URLs
- Backfill solo con autorización del equipo
- App Check enforcement solo después de validar con builds de distribución
- No ejecutar `--production` flag en scripts locales
- Llaves de keystore Android en almacenamiento seguro (1Password, etc.)
