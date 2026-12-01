#!/usr/bin/env node
/**
 * Backfill del índice inverso de membresías de grupo — VERSIÓN PRODUCTIVA
 *
 * Diferencias respecto a la versión de emulador
 * (backfill_group_membership_index.js):
 *   - Usa Application Default Credentials (ADC) contra Firestore real.
 *   - No establece FIRESTORE_EMULATOR_HOST.
 *   - Requiere --confirm-production=<PROJECT_ID> explícito para escritura.
 *   - Requiere --no-dry-run Y --confirm-production juntos para escribir.
 *   - Verificación previa de que FIRESTORE_EMULATOR_HOST no está definido.
 *   - Bloquea ejecución si PROJECT_ID es un proyecto demo/emulador.
 *
 * Uso:
 *   # Leer credenciales ADC primero:
 *   gcloud auth application-default login
 *
 *   # Dry-run (siempre seguro):
 *   node scripts/backfill_group_membership_index_prod.js \
 *     --project=vigoria-fe224
 *
 *   # Escritura real (requiere doble confirmación):
 *   node scripts/backfill_group_membership_index_prod.js \
 *     --project=vigoria-fe224 \
 *     --no-dry-run \
 *     --confirm-production=vigoria-fe224
 *
 * Precauciones:
 *   - Usar arrayUnion: no elimina groupIds existentes, es idempotente.
 *   - Omite usuarios con deletionLock activo.
 *   - Solo añade groupIds donde el member doc realmente existe (no reconstruye
 *     membresías ya eliminadas donde el doc de members fue borrado).
 *   - El registro de UIDs modificados permite rollback manual limitado.
 *
 * ADVERTENCIA: ejecutar SOLO con autorización explícita del propietario del proyecto.
 */

'use strict';

// ─── Safety: verificar ausencia de emulador ANTES de cualquier import ────────

if (process.env.FIRESTORE_EMULATOR_HOST) {
  console.error('ERROR: FIRESTORE_EMULATOR_HOST está definido.');
  console.error('Esta versión productiva no debe usarse con el emulador.');
  console.error('Use backfill_group_membership_index.js para el emulador.');
  process.exit(1);
}

let initializeApp, getApps, cert, getFirestore;
try {
  ({ initializeApp, getApps, cert } = require('firebase-admin/app'));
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

const DRY_RUN             = !('no-dry-run' in args);
const PROJECT_ID          = args.project || process.env.GCLOUD_PROJECT;
const CONFIRM_PRODUCTION  = args['confirm-production'];
const TARGET_UID          = args.uid   || null;
const BATCH_SIZE          = parseInt(args.batch || '50', 10);

// ─── Safety guards ────────────────────────────────────────────────────────────

if (!PROJECT_ID) {
  console.error('ERROR: se requiere --project=<PROJECT_ID>');
  process.exit(1);
}

// Bloquear proyectos demo o emulador
if (PROJECT_ID.startsWith('demo-') || PROJECT_ID === 'test' || PROJECT_ID === 'local') {
  console.error(`ERROR: PROJECT_ID "${PROJECT_ID}" parece un entorno de prueba.`);
  console.error('Use backfill_group_membership_index.js (versión emulador) para proyectos demo.');
  process.exit(1);
}

if (!DRY_RUN) {
  if (!CONFIRM_PRODUCTION) {
    console.error('ERROR: escritura real requiere --confirm-production=<PROJECT_ID>');
    console.error(`Pase: --confirm-production=${PROJECT_ID}`);
    process.exit(1);
  }
  if (CONFIRM_PRODUCTION !== PROJECT_ID) {
    console.error(`ERROR: --confirm-production="${CONFIRM_PRODUCTION}" no coincide con --project="${PROJECT_ID}"`);
    process.exit(1);
  }
}

// ─── Inicialización con ADC ───────────────────────────────────────────────────
// Application Default Credentials: requiere `gcloud auth application-default login`
// o una variable GOOGLE_APPLICATION_CREDENTIALS con ruta al service account JSON.

if (getApps().length === 0) {
  initializeApp({ projectId: PROJECT_ID });
}

const db = getFirestore();
db.settings({ ignoreUndefinedProperties: true });
const { FieldValue } = require('firebase-admin/firestore');

// ─── Core logic (idéntica a versión emulador) ─────────────────────────────────

async function hasDeletionLock(uid) {
  const doc = await db.collection('deletionLocks').doc(uid).get();
  return doc.exists;
}

async function getActualGroupIds(uid) {
  const modernSnap = await db
    .collectionGroup('members')
    .where('userId', '==', uid)
    .get();

  const groupIds = new Set(
    modernSnap.docs.map((doc) => {
      const parts = doc.ref.path.split('/');
      return parts[1];
    })
  );

  const indexSnap = await db.collection('userGroupMemberships').doc(uid).get();
  const knownGroupIds = indexSnap.exists ? (indexSnap.data()?.groupIds || []) : [];

  await Promise.all(
    knownGroupIds.map(async (gid) => {
      if (groupIds.has(gid)) return;
      const memberDoc = await db.doc(`groups/${gid}/members/${uid}`).get();
      if (memberDoc.exists) groupIds.add(gid);
    })
  );

  return [...groupIds];
}

async function getIndexedGroupIds(uid) {
  const snap = await db.collection('userGroupMemberships').doc(uid).get();
  if (!snap.exists) return [];
  return snap.data()?.groupIds || [];
}

async function loadUids() {
  if (TARGET_UID) return [TARGET_UID];
  const snap = await db.collection('users').select().get();
  return snap.docs.map((d) => d.id);
}

// ─── Main ─────────────────────────────────────────────────────────────────────

async function main() {
  console.log('══════════════════════════════════════════════════════════════');
  console.log(' backfill_group_membership_index — PRODUCCIÓN — VigoriaFit S8');
  console.log('══════════════════════════════════════════════════════════════');
  console.log(`Proyecto   : ${PROJECT_ID} (Firestore REAL)`);
  console.log(`Modo       : ${DRY_RUN ? 'DRY RUN (sin escritura)' : '⚠️  ESCRITURA REAL EN PRODUCCIÓN'}`);
  console.log(`UID filtro : ${TARGET_UID || '(todos)'}`);
  console.log(`Batch size : ${BATCH_SIZE}`);
  if (!DRY_RUN) {
    console.log(`Confirmado : ${CONFIRM_PRODUCTION}`);
    console.log('\n⚠️  ESCRIBIENDO EN FIRESTORE PRODUCTIVO. Ctrl+C para cancelar (5s)...\n');
    await new Promise((r) => setTimeout(r, 5000));
  }
  console.log('──────────────────────────────────────────────────────────────\n');

  const uids = await loadUids();
  console.log(`UIDs a procesar: ${uids.length}\n`);

  const toWrite   = [];
  const skipped   = [];
  const errors    = [];
  const writtenUids = [];

  for (let i = 0; i < uids.length; i += BATCH_SIZE) {
    const chunk = uids.slice(i, i + BATCH_SIZE);
    await Promise.all(
      chunk.map(async (uid) => {
        try {
          if (await hasDeletionLock(uid)) {
            skipped.push({ uid, reason: 'deletion_lock_activo' });
            return;
          }

          const [actualIds, indexedIds] = await Promise.all([
            getActualGroupIds(uid),
            getIndexedGroupIds(uid),
          ]);

          if (actualIds.length === 0) {
            skipped.push({ uid, reason: 'sin_membresías' });
            return;
          }

          const indexedSet = new Set(indexedIds);
          const missingGroupIds = actualIds.filter((gid) => !indexedSet.has(gid));

          if (missingGroupIds.length === 0) {
            skipped.push({ uid, reason: `índice_consistente(${actualIds.length} grupos)` });
            return;
          }

          toWrite.push({ uid, missingGroupIds, currentGroupIds: indexedIds });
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
    console.log('\n[DRY RUN] Sin cambios. Actualizaciones que se aplicarían:');
    toWrite.forEach(({ uid, missingGroupIds, currentGroupIds }) => {
      console.log(`  uid=${uid}`);
      console.log(`    actual: [${currentGroupIds.join(', ') || 'vacío'}]`);
      console.log(`    añadir: [${missingGroupIds.join(', ')}]`);
    });
    if (errors.length > 0) {
      console.log('\nErrores de análisis:');
      errors.forEach((e) => console.log(`  uid=${e.uid} ${e.error}`));
    }
    console.log('\n[DRY RUN] Para escritura real: --no-dry-run --confirm-production=' + PROJECT_ID);
    return;
  }

  let writeErrors = 0;
  for (const { uid, missingGroupIds } of toWrite) {
    try {
      await db.collection('userGroupMemberships').doc(uid).set(
        {
          groupIds: FieldValue.arrayUnion(...missingGroupIds),
          backfilledAt: new Date().toISOString(),
          updatedAt: FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      writtenUids.push(uid);
      console.log(`  ✓ uid=${uid} añadidos=[${missingGroupIds.join(', ')}]`);
    } catch (err) {
      writeErrors++;
      errors.push({ uid, error: `escritura: ${err.message}` });
      console.error(`  ✗ uid=${uid} ERROR: ${err.message}`);
    }
  }

  console.log(`\n✓ Backfill productivo completado:`);
  console.log(`  Escritos   : ${writtenUids.length} usuarios`);
  console.log(`  Omitidos   : ${skipped.length}`);
  console.log(`  Errores    : ${writeErrors}`);

  if (writtenUids.length > 0) {
    console.log('\n── Registro para rollback ──────────────────────────────────────');
    console.log('UIDs modificados (rollback: quitar groupIds añadidos de cada uno):');
    writtenUids.forEach((uid) => console.log(`  ${uid}`));
  }
}

main().catch((err) => {
  console.error('FATAL:', err.message);
  process.exit(1);
});
