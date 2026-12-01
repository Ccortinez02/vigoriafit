#!/usr/bin/env node
/**
 * Backfill histórico de membresías — Sprint 8 / H14
 *
 * Uso:
 *   node scripts/backfill_memberships.js --project=<PROJECT_ID> [--dry-run] [--uid=<UID>] [--batch=50]
 *
 * Por defecto: --dry-run está ACTIVO. Se requiere --no-dry-run para escritura real.
 * Siempre opera contra el emulador de Firestore a menos que se pase --production.
 *
 * ADVERTENCIA: nunca ejecutar con --production sin autorización explícita.
 */

'use strict';

// firebase-admin may be installed in functions/ or root node_modules
let initializeApp, getApps, getFirestore;
try {
  ({ initializeApp, getApps } = require('firebase-admin/app'));
  ({ getFirestore } = require('firebase-admin/firestore'));
} catch (_) {
  const admin = require(require.resolve('firebase-admin', { paths: [
    require('path').join(__dirname, '..', 'functions', 'node_modules'),
    __dirname,
  ]}));
  initializeApp = admin.initializeApp.bind(admin);
  getApps = () => admin.apps;
  getFirestore = () => admin.firestore();
}
const path = require('path');

// ─── Argument parsing ────────────────────────────────────────────────────────

const args = process.argv.slice(2).reduce((acc, arg) => {
  const [key, val] = arg.replace(/^--/, '').split('=');
  acc[key] = val === undefined ? true : val;
  return acc;
}, {});

const DRY_RUN = !('no-dry-run' in args);
const PRODUCTION = 'production' in args;
const PROJECT_ID = args.project || process.env.GCLOUD_PROJECT || process.env.FIREBASE_PROJECT;
const TARGET_UID = args.uid || null;
const BATCH_SIZE = parseInt(args.batch || '50', 10);

// ─── Safety guards ────────────────────────────────────────────────────────────

if (!PROJECT_ID) {
  console.error('ERROR: se requiere --project=<PROJECT_ID>');
  process.exit(1);
}

if (PRODUCTION) {
  console.error('ERROR: --production está bloqueado en esta versión. Contactar al admin de BD.');
  process.exit(1);
}

if (!DRY_RUN) {
  console.warn('AVISO: modo escritura real activado. Usando emulador.');
}

// ─── Emulator connection (never production) ───────────────────────────────────

const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.FIRESTORE_EMULATOR_HOST = EMULATOR_HOST;

if (getApps().length === 0) {
  initializeApp({ projectId: PROJECT_ID });
}

const db = getFirestore();
db.settings({ ignoreUndefinedProperties: true });

// ─── Types ────────────────────────────────────────────────────────────────────

/**
 * @typedef {{ uid: string, planId: string, startDate: string, endDate: string | null, status: 'active' | 'expired' | 'cancelled' }} MembershipRecord
 * @typedef {{ uid: string, reason: string }} SkippedRecord
 */

// ─── Core logic ───────────────────────────────────────────────────────────────

/**
 * Load all uids to process, optionally filtered by --uid.
 * @returns {Promise<string[]>}
 */
async function loadUids() {
  if (TARGET_UID) return [TARGET_UID];
  const snap = await db.collection('users').select().get();
  return snap.docs.map((d) => d.id);
}

/**
 * Check if a uid is marked as pending deletion — skip those.
 * @param {string} uid
 * @returns {Promise<boolean>}
 */
async function isPendingDeletion(uid) {
  const doc = await db.doc(`users/${uid}/private/deletion_request`).get();
  return doc.exists;
}

/**
 * Derive membership history for a uid from the existing subscriptions sub-collection.
 * Returns the records that need to be written to `memberships/{uid}/history`.
 * @param {string} uid
 * @returns {Promise<MembershipRecord[]>}
 */
async function deriveHistory(uid) {
  const subsSnap = await db.collection(`users/${uid}/subscriptions`).orderBy('createdAt').get();
  if (subsSnap.empty) return [];

  return subsSnap.docs.map((doc) => {
    const d = doc.data();
    return {
      uid,
      planId: d.planId || doc.id,
      startDate: d.startDate || d.createdAt?.toDate?.().toISOString?.() || 'unknown',
      endDate: d.endDate ? (d.endDate.toDate?.().toISOString?.() || d.endDate) : null,
      status: d.status || (d.endDate ? 'expired' : 'active'),
      sourceDoc: doc.id,
    };
  });
}

/**
 * Validate that the membership record doesn't duplicate an existing one.
 * @param {string} uid
 * @param {MembershipRecord} record
 * @returns {Promise<boolean>} true if the record is new (should be written)
 */
async function isNewRecord(uid, record) {
  const existing = await db
    .collection(`memberships/${uid}/history`)
    .where('planId', '==', record.planId)
    .where('startDate', '==', record.startDate)
    .limit(1)
    .get();
  return existing.empty;
}

// ─── Main ─────────────────────────────────────────────────────────────────────

async function main() {
  console.log('═══════════════════════════════════════════════');
  console.log(' backfill_memberships — VigoriaFit Sprint 8/H14');
  console.log('═══════════════════════════════════════════════');
  console.log(`Proyecto   : ${PROJECT_ID}`);
  console.log(`Emulador   : ${EMULATOR_HOST}`);
  console.log(`Modo       : ${DRY_RUN ? 'DRY RUN (sin escritura)' : 'ESCRITURA REAL'}`);
  console.log(`UID filtro : ${TARGET_UID || '(todos)'}`);
  console.log(`Batch size : ${BATCH_SIZE}`);
  console.log('───────────────────────────────────────────────\n');

  const uids = await loadUids();
  console.log(`UIDs a procesar: ${uids.length}\n`);

  /** @type {MembershipRecord[]} */
  const toWrite = [];
  /** @type {SkippedRecord[]} */
  const skipped = [];
  let errors = 0;

  // Process in batches
  for (let i = 0; i < uids.length; i += BATCH_SIZE) {
    const chunk = uids.slice(i, i + BATCH_SIZE);
    await Promise.all(
      chunk.map(async (uid) => {
        try {
          // Skip accounts pending deletion (H14 requirement)
          if (await isPendingDeletion(uid)) {
            skipped.push({ uid, reason: 'pending_deletion' });
            return;
          }

          const records = await deriveHistory(uid);
          if (records.length === 0) {
            skipped.push({ uid, reason: 'no_subscriptions' });
            return;
          }

          for (const record of records) {
            if (await isNewRecord(uid, record)) {
              toWrite.push(record);
            } else {
              skipped.push({ uid, reason: `duplicate:${record.planId}:${record.startDate}` });
            }
          }
        } catch (err) {
          console.error(`  ERROR uid=${uid}: ${err.message}`);
          errors++;
        }
      })
    );
    process.stdout.write(`  Procesados ${Math.min(i + BATCH_SIZE, uids.length)}/${uids.length}\r`);
  }

  console.log(`\n\nResumen pre-escritura:`);
  console.log(`  Para escribir : ${toWrite.length} registros`);
  console.log(`  Omitidos      : ${skipped.length}`);
  console.log(`  Errores       : ${errors}`);

  if (DRY_RUN) {
    console.log('\n[DRY RUN] Sin cambios en Firestore. Registros que se escribirían:');
    toWrite.forEach((r) => {
      console.log(`  memberships/${r.uid}/history → plan=${r.planId} start=${r.startDate} status=${r.status}`);
    });
    if (skipped.length > 0) {
      console.log('\nRegistros omitidos:');
      skipped.slice(0, 10).forEach((s) => console.log(`  uid=${s.uid} razón=${s.reason}`));
      if (skipped.length > 10) console.log(`  ... y ${skipped.length - 10} más`);
    }
    console.log('\n[DRY RUN] Para ejecutar escritura real: --no-dry-run');
    return;
  }

  // Write in Firestore batches (max 500 ops per batch)
  const FIRESTORE_BATCH_LIMIT = 400;
  let written = 0;

  for (let i = 0; i < toWrite.length; i += FIRESTORE_BATCH_LIMIT) {
    const chunk = toWrite.slice(i, i + FIRESTORE_BATCH_LIMIT);
    const batch = db.batch();

    for (const record of chunk) {
      const { uid, ...data } = record;
      const ref = db.collection(`memberships/${uid}/history`).doc();
      batch.set(ref, { ...data, backfilledAt: new Date().toISOString() });
      written++;
    }

    await batch.commit();
    console.log(`  Escritos ${written}/${toWrite.length}...`);
  }

  console.log(`\n✓ Backfill completado: ${written} registros escritos`);
}

main().catch((err) => {
  console.error('FATAL:', err.message);
  process.exit(1);
});
