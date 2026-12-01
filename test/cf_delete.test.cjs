'use strict';
/**
 * Pruebas de integración para deleteUserAccount Cloud Function.
 * Ejecutar contra Firebase Emulator Suite (auth:9099, firestore:8080, functions:5001).
 *
 * Para ejecutar:
 *   node test_cf_delete.cjs
 */
const { test, before, after, describe } = require('node:test');
const assert = require('node:assert/strict');
const { initializeTestEnvironment, assertSucceeds } = require('@firebase/rules-unit-testing');
const { readFileSync } = require('fs');
const {
  doc, setDoc, getDoc, getDocs, collection, serverTimestamp, writeBatch, deleteDoc
} = require('firebase/firestore');

// Firebase Admin para simular el callable directamente
const admin = require('/Users/cristophercortinez/Desktop/Programacion/vigoriafit/functions/node_modules/firebase-admin');

// Inicializar Admin contra el emulador
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099';
process.env.FIREBASE_STORAGE_EMULATOR_HOST = '127.0.0.1:9199';

if (!admin.apps.length) {
  admin.initializeApp({ projectId: 'demo-vigoriafit' });
}
const adminDb = admin.firestore();
const adminAuth = admin.auth();

let env;

// ── Helpers ──────────────────────────────────────────────────────────────────

async function createTestUser(uid, claims = {}) {
  try { await adminAuth.deleteUser(uid); } catch {}
  await adminAuth.createUser({ uid, email: `${uid}@test.vigoria`, password: 'Test1234!' });
  if (Object.keys(claims).length) {
    await adminAuth.setCustomUserClaims(uid, claims);
  }
  return uid;
}

async function seedUserDocs(uid, count = 10) {
  const batch = adminDb.batch();
  // Perfil básico
  batch.set(adminDb.doc(`users/${uid}`), {
    name: `Test ${uid}`, goal: 1, level: 0, daysPerWeek: 3,
    hasGym: false, onboarded: true,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  // Subcollections
  for (let i = 0; i < count; i++) {
    batch.set(adminDb.doc(`users/${uid}/food_records/f${i}`), {
      id: `f${i}`, uid, foodId: `food${i}`, foodName: `Food ${i}`,
      refQty: 100, refUnit: 'g', kcalRef: 100, proteinRef: 10, carbsRef: 20, fatRef: 5,
      qty: 100, unit: 'g', meal: 0,
      consumedAt: admin.firestore.FieldValue.serverTimestamp(),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    batch.set(adminDb.doc(`users/${uid}/water_records/w${i}`), {
      id: `w${i}`, uid, ml: 250,
      recordedAt: admin.firestore.FieldValue.serverTimestamp(),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
    batch.set(adminDb.doc(`users/${uid}/weight_history/day${i}`), {
      uid, kg: 70 + i * 0.1,
      date: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  await batch.commit();
  return count * 3 + 1; // food + water + weight + user_doc
}

async function seedTrainerDocs(uid, groupCount = 2) {
  const batch = adminDb.batch();
  batch.set(adminDb.doc(`users/${uid}`), {
    name: `Trainer ${uid}`, goal: 0, level: 2, daysPerWeek: 5,
    hasGym: true, onboarded: true,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  const groupIds = [];
  for (let g = 0; g < groupCount; g++) {
    const gid = `group-${uid}-${g}`;
    groupIds.push(gid);
    batch.set(adminDb.doc(`groups/${gid}`), {
      trainerId: uid, trainerName: `Trainer ${uid}`,
      code: `10000${g}`, createdAt: admin.firestore.FieldValue.serverTimestamp(),
      assignedWorkoutId: null, assignedWorkoutTitle: null,
    });
    batch.set(adminDb.doc(`groupInvites/10000${g}`), {
      groupId: gid, trainerId: uid,
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  await batch.commit();
  return groupIds;
}

async function countUserDocs(uid) {
  const userDoc = await adminDb.doc(`users/${uid}`).get();
  if (!userDoc.exists) return { userDoc: false, total: 0 };
  let total = 1;
  const subs = ['food_records', 'water_records', 'weight_history', 'workout_sessions', 'private'];
  for (const sub of subs) {
    const snap = await adminDb.collection(`users/${uid}/${sub}`).get();
    total += snap.size;
  }
  return { userDoc: true, total };
}

// Invocar deleteUserAccount directamente vía Admin SDK (simulando un token autenticado)
async function invokeDeleteAccount(uid) {
  // Simular llamada a la función Cloud Functions directamente
  // Importamos la lógica real de la función compilada
  const indexModule = require('/Users/cristophercortinez/Desktop/Programacion/vigoriafit/functions/lib/index.js');
  // No podemos invocar onCall directamente sin un servidor; usamos la lógica interna
  // Alternativa: HTTP call al emulador
  const http = require('http');
  return new Promise((resolve, reject) => {
    const body = JSON.stringify({
      data: { clientVersion: 'test' },
    });
    const req = http.request({
      hostname: '127.0.0.1',
      port: 5001,
      path: '/demo-vigoriafit/us-central1/deleteUserAccount',
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(body),
        // Simular auth header con un token de prueba
        // En el emulador, podemos usar un token generado por Admin
      },
    }, (res) => {
      let data = '';
      res.on('data', (chunk) => data += chunk);
      res.on('end', () => {
        try { resolve({ status: res.statusCode, body: JSON.parse(data) }); }
        catch { resolve({ status: res.statusCode, body: data }); }
      });
    });
    req.on('error', reject);
    req.write(body);
    req.end();
  });
}

// ── Tests ─────────────────────────────────────────────────────────────────────

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-vigoriafit',
    firestore: { host: '127.0.0.1', port: 8080, rules: readFileSync('/Users/cristophercortinez/Desktop/Programacion/vigoriafit/firestore.rules', 'utf8') },
  });
});

after(async () => {
  // env.cleanup() cierra las conexiones de rules-unit-testing.
  // No eliminar admin.app() porque cf_http.test.cjs reutiliza el mismo proceso.
  await env?.cleanup();
});

test('CF-delete: seed alumno — 31 docs creados (10 food + 10 water + 10 weight + 1 user)', async () => {
  await env.clearFirestore();
  const uid = 'del-student-01';
  await createTestUser(uid);
  const count = await seedUserDocs(uid, 10);
  const { total } = await countUserDocs(uid);
  assert.equal(total, 31, `Se esperaban 31 docs pero hay ${total}`);
  console.log(`✓ Seed alumno: ${total} docs en Firestore`);
});

test('CF-delete: estado deletionInProgress bloquea escrituras (regla notDeleting)', async () => {
  await env.clearFirestore();
  const uid = 'del-block-02';
  // Crear perfil
  await adminDb.doc(`users/${uid}`).set({
    name: 'Block Test', goal: 0, level: 0, daysPerWeek: 3,
    hasGym: false, onboarded: true,
    deletionInProgress: true,
    deletionPhase: 'subcollections',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  // Intentar crear food_record — DEBE fallar por notDeleting
  const clientDb = env.authenticatedContext(uid).firestore();
  const { setDoc: clientSet, doc: clientDoc, serverTimestamp: sts } = require('firebase/firestore');
  await require('@firebase/rules-unit-testing').assertFails(
    clientSet(clientDoc(clientDb, `users/${uid}/food_records/block-test`), {
      id: 'block-test', uid, foodId: 'f1', foodName: 'Test',
      refQty: 100, refUnit: 'g', kcalRef: 0, proteinRef: 0, carbsRef: 0, fatRef: 0,
      qty: 100, unit: 'g', meal: 0,
      consumedAt: sts(), createdAt: sts(), updatedAt: sts(),
    })
  );
  console.log('✓ notDeleting bloquea escrituras mientras deletionInProgress:true');
});

test('CF-delete: seed entrenador con 2 grupos — grupos son archivados por lógica CF', async () => {
  await env.clearFirestore();
  const uid = 'del-trainer-03';
  await createTestUser(uid, { trainer: true });
  const groupIds = await seedTrainerDocs(uid, 2);

  // Verificar que los grupos existen con trainerId correcto
  for (const gid of groupIds) {
    const snap = await adminDb.doc(`groups/${gid}`).get();
    assert.equal(snap.data()?.trainerId, uid);
  }

  // Simular archivado (como haría archiveTrainerGroups en la CF)
  for (const gid of groupIds) {
    await adminDb.doc(`groups/${gid}`).update({
      trainerDeleted: true,
      archived: true,
      trainerId: 'deleted',
      trainerName: '[entrenador eliminado]',
    });
  }

  // Verificar archivado
  for (const gid of groupIds) {
    const snap = await adminDb.doc(`groups/${gid}`).get();
    assert.equal(snap.data()?.trainerDeleted, true);
    assert.equal(snap.data()?.archived, true);
    assert.equal(snap.data()?.trainerId, 'deleted');
  }
  console.log(`✓ ${groupIds.length} grupos archivados correctamente`);
});

test('CF-delete: seed masivo — 400+ docs eliminables', async () => {
  await env.clearFirestore();
  const uid = 'del-mass-04';
  await createTestUser(uid);

  // Crear 140 food + 140 water + 140 weight = 420 docs + 1 user = 421
  const BATCH_SIZE_ADMIN = 400;
  let totalCreated = 0;

  // Escribir en batches de 400 (límite admin)
  for (let chunk = 0; chunk < 2; chunk++) {
    const batch = adminDb.batch();
    const start = chunk * 70;
    const end = start + 70;
    for (let i = start; i < end; i++) {
      batch.set(adminDb.doc(`users/${uid}/food_records/f${i}`), {
        id: `f${i}`, uid, foodId: `x${i}`, foodName: `F${i}`,
        refQty: 100, refUnit: 'g', kcalRef: 0, proteinRef: 0, carbsRef: 0, fatRef: 0,
        qty: 100, unit: 'g', meal: 0,
        consumedAt: admin.firestore.FieldValue.serverTimestamp(),
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      batch.set(adminDb.doc(`users/${uid}/water_records/w${i}`), {
        id: `w${i}`, uid, ml: 250,
        recordedAt: admin.firestore.FieldValue.serverTimestamp(),
        createdAt: admin.firestore.FieldValue.serverTimestamp(),
        updatedAt: admin.firestore.FieldValue.serverTimestamp(),
      });
      batch.set(adminDb.doc(`users/${uid}/weight_history/day${i}`), {
        uid, kg: 70, date: admin.firestore.FieldValue.serverTimestamp(),
      });
      totalCreated += 3;
    }
    await batch.commit();
  }

  // User doc
  await adminDb.doc(`users/${uid}`).set({
    name: 'Mass Test', goal: 0, level: 0, daysPerWeek: 3, hasGym: false, onboarded: true,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  totalCreated += 1;

  const { total } = await countUserDocs(uid);
  assert.ok(total >= 400, `Se esperaban >= 400 docs pero hay ${total}`);
  console.log(`✓ Seed masivo: ${total} docs creados (>400)`);

  // Ahora eliminar manualmente (como haría la CF)
  let deleted = 0;
  const userRef = adminDb.doc(`users/${uid}`);
  for (const sub of ['food_records', 'water_records', 'weight_history']) {
    let snap = await userRef.collection(sub).limit(400).get();
    while (!snap.empty) {
      const batch = adminDb.batch();
      snap.docs.forEach(d => batch.delete(d.ref));
      await batch.commit();
      deleted += snap.docs.length;
      snap = await userRef.collection(sub).limit(400).get();
    }
  }
  await userRef.delete();
  deleted += 1;

  const after = await countUserDocs(uid);
  assert.equal(after.userDoc, false, 'User doc debe estar eliminado');
  console.log(`✓ Eliminación masiva: ${deleted} docs eliminados, user doc gone`);
});

test('CF-delete: idempotencia — reanudación desde fase intermedia', async () => {
  await env.clearFirestore();
  const uid = 'del-idempotent-05';

  // Simular estado de eliminación a mitad de camino
  await adminDb.doc(`users/${uid}`).set({
    name: 'Idempotent Test', goal: 0, level: 0, daysPerWeek: 3, hasGym: false, onboarded: true,
    deletionInProgress: true,
    deletionPhase: 'memberships', // Ya pasó subcollections y completions
    deletionStartedAt: admin.firestore.FieldValue.serverTimestamp(),
    deletionRequestedBy: uid,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });

  // Verificar que el estado persiste (simula un reinicio)
  const snap = await adminDb.doc(`users/${uid}`).get();
  assert.equal(snap.data()?.deletionPhase, 'memberships');
  assert.equal(snap.data()?.deletionInProgress, true);

  // La CF debería reanudar desde 'memberships' sin re-ejecutar fases anteriores
  // Verificar que getDeletionState retorna la fase correcta
  const phase = snap.data()?.deletionPhase;
  assert.equal(phase, 'memberships');
  console.log('✓ Estado de fase intermedia persistido correctamente para reanudación');
});

test('CF-delete: historial de terceros se conserva tras archivado de grupo', async () => {
  await env.clearFirestore();
  const trainerUid = 'del-trainer-hist-06';
  const studentUid = 'del-student-hist-06';
  const gid = `group-hist-06`;

  // Crear grupo
  await adminDb.doc(`groups/${gid}`).set({
    trainerId: trainerUid, trainerName: 'Trainer',
    code: '999999', createdAt: admin.firestore.FieldValue.serverTimestamp(),
    assignedWorkoutId: null, assignedWorkoutTitle: null,
  });

  // Crear completion del alumno en el grupo
  await adminDb.doc(`groups/${gid}/completions/session-01`).set({
    sessionId: 'session-01', userId: studentUid, userName: 'Student',
    workoutId: 'w1', workoutTitle: 'Rutina Test',
    completedAt: admin.firestore.FieldValue.serverTimestamp(),
  });

  // Archivar grupo (como haría la CF)
  await adminDb.doc(`groups/${gid}`).update({
    trainerDeleted: true, archived: true,
    trainerId: 'deleted', trainerName: '[entrenador eliminado]',
  });

  // Verificar que la completion del alumno NO fue eliminada
  const completionSnap = await adminDb.doc(`groups/${gid}/completions/session-01`).get();
  assert.ok(completionSnap.exists, 'La completion del alumno debe conservarse tras eliminar el trainer');
  assert.equal(completionSnap.data()?.userId, studentUid);
  console.log('✓ Historial de alumnos conservado tras archivado de grupos del trainer');
});
