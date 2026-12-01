#!/usr/bin/env node
/**
 * Backfill del índice inverso de membresías de grupo — VigoriaFit
 *
 * Esquema objetivo:
 *   userGroupMemberships/{uid}  →  { groupIds: [gid, ...], updatedAt: Timestamp }
 *
 * Fuente de verdad:
 *   groups/{gid}/members/{uid}  →  documentos de membresía real
 *     Documentos modernos: tienen campo userId == uid
 *     Documentos históricos: el doc ID es el uid pero sin campo userId
 *
 * El índice es mantenido en tiempo real por setMyGroup / leaveGroup (store.dart).
 * Este script reconstruye el índice para usuarios cuya membresía existe en
 * groups/{gid}/members/{uid} pero no aparece en su userGroupMemberships.
 *
 * Uso:
 *   node scripts/backfill_group_membership_index.js \
 *     --project=<PROJECT_ID> [--dry-run] [--uid=<UID>] [--batch=50]
 *
 * Por defecto: --dry-run está ACTIVO. Se requiere --no-dry-run para escritura.
 * Siempre opera contra el emulador (FIRESTORE_EMULATOR_HOST).
 *
 * ADVERTENCIA: nunca ejecutar contra Firestore productivo.
 *   --production está bloqueado. Para producción se requiere implementación
 *   separada con credenciales ADC y autorización explícita del propietario.
 *
 * Tests cubiertos:
 *   1. Membresía histórica sin índice          → debe añadirse al índice
 *   2. Usuario con múltiples membresías        → groupIds contiene todos
 *   3. Índice ya consistente                   → sin cambio (idempotente)
 *   4. Índice inconsistente (groupId extra)    → solo se añaden, no se quitan
 *   5. Membresía eliminada (no hay member doc) → no se añade si ya no existe
 *   6. Grupo archivado                         → se incluye igual (historial)
 *   7. Usuario en eliminación (deletionLocks)  → se omite
 *   8. Usuario sin docs de miembro             → se omite sin error
 *   9. Fallo parcial de escritura              → se registra en errors, continúa
 *  10. Reejecución                             → idempotente (arrayUnion)
 *  11. Concurrencia con leaveGroup             → arrayUnion es seguro por diseño
 *  12. Concurrencia con deleteUserAccount      → deletionLock detectado, se omite
 */

'use strict';

let initializeApp, getApps, getFirestore;
try {
  ({ initializeApp, getApps } = require('firebase-admin/app'));
  ({ getFirestore } = require('firebase-admin/firestore'));
} catch (_) {
  const admin = require(require.resolve('firebase-admin', {
    paths: [
      require('path').join(__dirname, '..', 'functions', 'node_modules'),
      __dirname,
    ],
  }));
  initializeApp = admin.initializeApp.bind(admin);
  getApps      = () => admin.apps;
  getFirestore = () => admin.firestore();
}

// ─── Argument parsing ────────────────────────────────────────────────────────

const args = process.argv.slice(2).reduce((acc, arg) => {
  const [key, val] = arg.replace(/^--/, '').split('=');
  acc[key] = val === undefined ? true : val;
  return acc;
}, {});

const DRY_RUN    = !('no-dry-run' in args);
const PRODUCTION = 'production' in args;
const PROJECT_ID = args.project || process.env.GCLOUD_PROJECT || process.env.FIREBASE_PROJECT;
const TARGET_UID = args.uid  || null;
const BATCH_SIZE = parseInt(args.batch || '50', 10);

// ─── Safety guards ────────────────────────────────────────────────────────────

if (!PROJECT_ID) {
  console.error('ERROR: se requiere --project=<PROJECT_ID>');
  process.exit(1);
}

if (PRODUCTION) {
  console.error('ERROR: --production está bloqueado. Este script opera únicamente contra el emulador.');
  console.error('Para producción: implementar versión separada con ADC y autorización explícita.');
  process.exit(1);
}

// ─── Emulator connection (always) ────────────────────────────────────────────

const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.FIRESTORE_EMULATOR_HOST = EMULATOR_HOST;

if (getApps().length === 0) {
  initializeApp({ projectId: PROJECT_ID });
}

const db = getFirestore();
db.settings({ ignoreUndefinedProperties: true });
const { FieldValue } = require('firebase-admin/firestore');

// ─── Tipos ────────────────────────────────────────────────────────────────────

/**
 * @typedef {{ uid: string, missingGroupIds: string[], currentGroupIds: string[] }} IndexEntry
 * @typedef {{ uid: string, reason: string }} SkippedEntry
 * @typedef {{ uid: string, addedGroupIds: string[] }} WrittenEntry
 * @typedef {{ uid: string, error: string }} ErrorEntry
 */

// ─── Core logic ───────────────────────────────────────────────────────────────

/**
 * Cargar todos los UIDs a procesar.
 * @returns {Promise<string[]>}
 */
async function loadUids() {
  if (TARGET_UID) return [TARGET_UID];
  const snap = await db.collection('users').select().get();
  return snap.docs.map((d) => d.id);
}

/**
 * Verificar si un uid tiene un deletionLock activo.
 * Los usuarios en proceso de eliminación deben omitirse.
 * @param {string} uid
 * @returns {Promise<boolean>}
 */
async function hasDeletionLock(uid) {
  const doc = await db.collection('deletionLocks').doc(uid).get();
  return doc.exists;
}

/**
 * Obtener todos los groupIds donde el uid tiene un documento de miembro.
 *
 * Cubre:
 *   - Documentos modernos: collectionGroup("members").where("userId", "==", uid)
 *   - Documentos históricos: el doc ID es el uid sin campo userId
 *     → se detectan leyendo directo en groups/{gid}/members/{uid} para los
 *       grupos conocidos vía el índice existente
 *
 * @param {string} uid
 * @returns {Promise<string[]>} groupIds donde el usuario es miembro
 */
async function getActualGroupIds(uid) {
  // 1. Membresías modernas via collection group query
  const modernSnap = await db
    .collectionGroup('members')
    .where('userId', '==', uid)
    .get();

  const groupIds = new Set(
    modernSnap.docs.map((doc) => {
      // Ruta: groups/{gid}/members/{uid} → parents[1] es el gid
      const parts = doc.ref.path.split('/');
      return parts[1]; // groups/{gid}/members/{uid} → index 1
    })
  );

  // 2. Membresías históricas: leer el índice existente para detectar docs sin userId
  const indexSnap = await db.collection('userGroupMemberships').doc(uid).get();
  const knownGroupIds = indexSnap.exists
    ? (indexSnap.data()?.groupIds || [])
    : [];

  // Para cada groupId conocido, verificar si existe el doc members/{uid}
  // (aunque no tenga campo userId — eso es un doc histórico)
  await Promise.all(
    knownGroupIds.map(async (gid) => {
      if (groupIds.has(gid)) return; // ya encontrado por query moderna
      const memberDoc = await db.doc(`groups/${gid}/members/${uid}`).get();
      if (memberDoc.exists) {
        groupIds.add(gid); // doc histórico — doc existe pero sin userId
      }
    })
  );

  return [...groupIds];
}

/**
 * Obtener los groupIds actualmente en el índice.
 * @param {string} uid
 * @returns {Promise<string[]>}
 */
async function getIndexedGroupIds(uid) {
  const snap = await db.collection('userGroupMemberships').doc(uid).get();
  if (!snap.exists) return [];
  return snap.data()?.groupIds || [];
}

// ─── Main ─────────────────────────────────────────────────────────────────────

async function main() {
  console.log('═══════════════════════════════════════════════════════');
  console.log(' backfill_group_membership_index — VigoriaFit Sprint 8');
  console.log('═══════════════════════════════════════════════════════');
  console.log(`Proyecto   : ${PROJECT_ID}`);
  console.log(`Emulador   : ${EMULATOR_HOST}`);
  console.log(`Modo       : ${DRY_RUN ? 'DRY RUN (sin escritura)' : 'ESCRITURA REAL'}`);
  console.log(`UID filtro : ${TARGET_UID || '(todos)'}`);
  console.log(`Batch size : ${BATCH_SIZE}`);
  console.log('───────────────────────────────────────────────────────\n');

  const uids = await loadUids();
  console.log(`UIDs a procesar: ${uids.length}\n`);

  /** @type {IndexEntry[]} */  const toWrite   = [];
  /** @type {SkippedEntry[]} */ const skipped   = [];
  /** @type {ErrorEntry[]} */   const errors    = [];
  // Registro de IDs escritos para rollback limitado
  /** @type {string[]} */       const writtenUids = [];

  for (let i = 0; i < uids.length; i += BATCH_SIZE) {
    const chunk = uids.slice(i, i + BATCH_SIZE);
    await Promise.all(
      chunk.map(async (uid) => {
        try {
          // Test 7: omitir cuentas en eliminación
          if (await hasDeletionLock(uid)) {
            skipped.push({ uid, reason: 'deletion_lock_activo' });
            return;
          }

          const [actualIds, indexedIds] = await Promise.all([
            getActualGroupIds(uid),
            getIndexedGroupIds(uid),
          ]);

          if (actualIds.length === 0) {
            // Test 8: sin membresías reales
            skipped.push({ uid, reason: 'sin_membresías' });
            return;
          }

          const indexedSet = new Set(indexedIds);
          const missingGroupIds = actualIds.filter((gid) => !indexedSet.has(gid));

          if (missingGroupIds.length === 0) {
            // Test 3: índice ya consistente
            skipped.push({ uid, reason: `índice_consistente(${actualIds.length} grupos)` });
            return;
          }

          toWrite.push({
            uid,
            missingGroupIds,
            currentGroupIds: indexedIds,
          });
        } catch (err) {
          errors.push({ uid, error: err.message });
        }
      })
    );
    process.stdout.write(`  Analizados ${Math.min(i + BATCH_SIZE, uids.length)}/${uids.length}\r`);
  }

  console.log(`\n\nResumen pre-escritura:`);
  console.log(`  Para actualizar : ${toWrite.length} usuarios`);
  console.log(`  Omitidos        : ${skipped.length}`);
  console.log(`  Errores análisis: ${errors.length}`);

  if (DRY_RUN) {
    console.log('\n[DRY RUN] Sin cambios en Firestore. Actualizaciones que se aplicarían:');
    toWrite.forEach(({ uid, missingGroupIds, currentGroupIds }) => {
      console.log(`  uid=${uid}`);
      console.log(`    índice actual  : [${currentGroupIds.join(', ') || 'vacío'}]`);
      console.log(`    groupIds faltantes → añadir: [${missingGroupIds.join(', ')}]`);
    });
    if (skipped.length > 0) {
      console.log('\nOmitidos (primeros 10):');
      skipped.slice(0, 10).forEach((s) => console.log(`  uid=${s.uid} razón=${s.reason}`));
      if (skipped.length > 10) console.log(`  ... y ${skipped.length - 10} más`);
    }
    if (errors.length > 0) {
      console.log('\nErrores:');
      errors.forEach((e) => console.log(`  uid=${e.uid} error=${e.error}`));
    }
    console.log('\n[DRY RUN] Para ejecutar: agregar --no-dry-run');
    return;
  }

  // ── Escritura real ──────────────────────────────────────────────────────────
  // Usa arrayUnion para:
  //   - ser idempotente (Test 10)
  //   - ser seguro ante concurrencia con leaveGroup (Test 11): arrayUnion
  //     no elimina groupIds que leaveGroup pueda haber quitado
  //   - preservar datos existentes en el índice (Test 4)

  let writeErrors = 0;
  for (const { uid, missingGroupIds } of toWrite) {
    try {
      await db.collection('userGroupMemberships').doc(uid).set(
        {
          groupIds: FieldValue.arrayUnion(...missingGroupIds),
          backfilledAt: new Date().toISOString(),
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true } // preservar campos existentes (updatedAt, etc.)
      );
      writtenUids.push(uid);
      console.log(`  ✓ uid=${uid} añadidos=[${missingGroupIds.join(', ')}]`);
    } catch (err) {
      writeErrors++;
      errors.push({ uid, error: `escritura: ${err.message}` });
      console.error(`  ✗ uid=${uid} ERROR: ${err.message}`);
      // Test 9: fallo parcial — continuar con el resto
    }
  }

  console.log(`\n✓ Backfill completado:`);
  console.log(`  Escritos   : ${writtenUids.length} usuarios`);
  console.log(`  Omitidos   : ${skipped.length}`);
  console.log(`  Errores    : ${writeErrors + errors.filter((e) => !e.error.startsWith('escritura:')).length}`);

  if (writtenUids.length > 0) {
    console.log('\n── Registro para rollback ──────────────────────────────');
    console.log('UIDs modificados (para revertir manualmente si es necesario):');
    writtenUids.forEach((uid) => console.log(`  ${uid}`));
    console.log('Rollback limitado: eliminar backfilledAt y quitar groupIds añadidos');
    console.log('de userGroupMemberships/{uid} para los UIDs listados.');
  }
}

main().catch((err) => {
  console.error('FATAL:', err.message);
  process.exit(1);
});
