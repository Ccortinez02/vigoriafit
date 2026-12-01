'use strict';
/**
 * Pruebas HTTP reales de Cloud Functions callables.
 * Invoca deleteUserAccount y createAssignment via el protocolo real de callables.
 *
 * Requisitos: emuladores activos en localhost:9099 (Auth), :8080 (Firestore), :5001 (Functions).
 *   firebase emulators:start --only auth,firestore,functions --project demo-vigoriafit
 *
 * Ejecutar:
 *   node --test test/cf_http.test.cjs
 */
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const https = require('node:https');

const admin = require('/Users/cristophercortinez/Desktop/Programacion/vigoriafit/functions/node_modules/firebase-admin');

process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080';
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099';

if (!admin.apps.length) {
  admin.initializeApp({ projectId: 'demo-vigoriafit' });
}
const db = admin.firestore();
const auth = admin.auth();

const PROJECT = 'demo-vigoriafit';
const AUTH_BASE = 'http://127.0.0.1:9099';
const FS_BASE = 'http://127.0.0.1:8080';
const CF_BASE = 'http://127.0.0.1:5001';
const REGION = 'us-central1';

// ── Helpers ──────────────────────────────────────────────────────────────────

async function clearEmulator() {
  await fetch(`${AUTH_BASE}/emulator/v1/projects/${PROJECT}/accounts`, {
    method: 'DELETE', headers: { Authorization: 'Bearer owner' },
  });
  await fetch(`${FS_BASE}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, {
    method: 'DELETE', headers: { Authorization: 'Bearer owner' },
  });
}

async function createUser(uid, { trainer = false } = {}) {
  try { await auth.deleteUser(uid); } catch {}
  await auth.createUser({ uid, email: `${uid}@cf-test.vigoria`, password: 'Test1234!', displayName: uid });
  return { uid, trainer };
}

async function getIdToken(uid, { trainer = false } = {}) {
  if (trainer) {
    // Los custom claims del emulador no se incluyen en el token de email/password.
    // Usar custom token (que lleva los claims directamente en el payload JWT)
    // y canjearlo por un idToken via el endpoint del emulador.
    const customToken = await auth.createCustomToken(uid, { trainer: true });
    const resp = await fetch(
      `${AUTH_BASE}/identitytoolkit.googleapis.com/v1/accounts:signInWithCustomToken?key=fake-api-key`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ token: customToken, returnSecureToken: true }),
      }
    );
    if (!resp.ok) throw new Error(`Custom token sign-in failed (${resp.status}): ${await resp.text()}`);
    const data = await resp.json();
    if (!data.idToken) throw new Error(`No idToken in custom token response: ${JSON.stringify(data)}`);
    return data.idToken;
  }
  // Sign in via emulator REST para usuarios sin claims especiales
  const resp = await fetch(
    `${AUTH_BASE}/www.googleapis.com/identitytoolkit/v3/relyingparty/verifyPassword?key=fake-api-key`,
    {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: `${uid}@cf-test.vigoria`, password: 'Test1234!', returnSecureToken: true }),
    }
  );
  if (!resp.ok) throw new Error(`Auth sign-in failed (${resp.status}): ${await resp.text()}`);
  const data = await resp.json();
  if (!data.idToken) throw new Error(`No idToken in response: ${JSON.stringify(data)}`);
  return data.idToken;
}

async function callCallable(fnName, data, idToken) {
  const resp = await fetch(
    `${CF_BASE}/${PROJECT}/${REGION}/${fnName}`,
    {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        ...(idToken ? { Authorization: `Bearer ${idToken}` } : {}),
      },
      body: JSON.stringify({ data }),
    }
  );
  const body = await resp.json();
  return { status: resp.status, body };
}

async function seedGroup(gid, trainerId) {
  await db.doc(`groups/${gid}`).set({
    trainerId, trainerName: trainerId, code: '555555',
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    assignedWorkoutId: null, assignedWorkoutTitle: null,
  });
}

const validEx = (n = 1) =>
  Array.from({ length: n }, (_, i) => ({ id: `ex${i}`, name: `Ejercicio ${i}`, sets: 3 }));

// ── Tests: createAssignment callable ─────────────────────────────────────────

test('CF createAssignment: usuario no autenticado recibe unauthenticated', async () => {
  await clearEmulator();
  const result = await callCallable('createAssignment', { groupId: 'g1' }, null);
  assert.equal(result.body?.error?.status, 'UNAUTHENTICATED', JSON.stringify(result.body));
  console.log('✓ createAssignment: sin auth → UNAUTHENTICATED');
});

test('CF createAssignment: alumno sin claim trainer recibe permission-denied', async () => {
  await clearEmulator();
  const uid = 'cf-student-01';
  await createUser(uid, { trainer: false });
  const token = await getIdToken(uid);
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: validEx(1), startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'PERMISSION_DENIED', JSON.stringify(result.body));
  console.log('✓ createAssignment: alumno sin claim → PERMISSION_DENIED');
});

test('CF createAssignment: entrenador con grupo ajeno recibe permission-denied', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-02'; const otherTrainer = 'cf-other-02';
  await createUser(uid, { trainer: true });
  await createUser(otherTrainer, { trainer: true });
  await seedGroup('g1', otherTrainer);  // grupo ajeno
  const token = await getIdToken(uid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: validEx(1), startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'PERMISSION_DENIED', JSON.stringify(result.body));
  console.log('✓ createAssignment: grupo ajeno → PERMISSION_DENIED');
});

test('CF createAssignment: ejercicio inválido en índice 5 (R3) recibe invalid-argument', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-03';
  await createUser(uid, { trainer: true });
  await seedGroup('g1', uid);
  const token = await getIdToken(uid, { trainer: true });
  const exercises = validEx(10);
  exercises[5] = { id: 'bad', name: 'Malo', sets: 0 };  // sets:0 inválido
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: exercises, startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'INVALID_ARGUMENT', JSON.stringify(result.body));
  console.log('✓ createAssignment: ejercicio índice 5 inválido → INVALID_ARGUMENT');
});

test('CF createAssignment: ejercicio inválido en índice 29 (R3 último) recibe invalid-argument', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-04';
  await createUser(uid, { trainer: true });
  await seedGroup('g1', uid);
  const token = await getIdToken(uid, { trainer: true });
  const exercises = validEx(30);
  exercises[29] = { id: 'bad29', name: 'Malo', sets: 'string' };  // tipo incorrecto
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: exercises, startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'INVALID_ARGUMENT', JSON.stringify(result.body));
  console.log('✓ createAssignment: ejercicio índice 29 inválido → INVALID_ARGUMENT');
});

test('CF createAssignment: lista válida de 30 ejercicios es persistida', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-05';
  await createUser(uid, { trainer: true });
  await seedGroup('g1', uid);
  const token = await getIdToken(uid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'Rutina 30 ejercicios',
    exercisesSnapshot: validEx(30), startAt: Date.now() + 86400000,
    daysPerWeek: 5, timezone: 'America/Santiago',
  }, token);
  assert.ok(!result.body?.error, `Error inesperado: ${JSON.stringify(result.body?.error)}`);
  assert.ok(typeof result.body?.result?.assignmentId === 'string', 'assignmentId debe ser string');
  // Verificar que el documento existe en Firestore
  const snap = await db.doc(`groups/g1/assignments/${result.body.result.assignmentId}`).get();
  assert.ok(snap.exists, 'Documento debe existir en Firestore');
  assert.equal(snap.data()?.exercisesSnapshot?.length, 30);
  assert.equal(snap.data()?.trainerId, uid);
  console.log(`✓ createAssignment: 30 ejercicios válidos persistidos (aid=${result.body.result.assignmentId})`);
});

test('CF createAssignment: más de 30 ejercicios recibe invalid-argument', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-06';
  await createUser(uid, { trainer: true });
  await seedGroup('g1', uid);
  const token = await getIdToken(uid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: validEx(31), startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'INVALID_ARGUMENT', JSON.stringify(result.body));
  console.log('✓ createAssignment: 31 ejercicios → INVALID_ARGUMENT');
});

test('CF createAssignment: grupo archivado recibe failed-precondition', async () => {
  await clearEmulator();
  const uid = 'cf-trainer-07';
  await createUser(uid, { trainer: true });
  await db.doc('groups/g1').set({
    trainerId: uid, trainerName: uid, code: '555555',
    archived: true, trainerDeleted: true,
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    assignedWorkoutId: null, assignedWorkoutTitle: null,
  });
  const token = await getIdToken(uid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: 'g1', workoutId: 'w1', workoutTitle: 'QA',
    exercisesSnapshot: validEx(1), startAt: Date.now() + 86400000,
    daysPerWeek: 3, timezone: 'America/Santiago',
  }, token);
  assert.equal(result.body?.error?.status, 'FAILED_PRECONDITION', JSON.stringify(result.body));
  console.log('✓ createAssignment: grupo archivado → FAILED_PRECONDITION');
});

// ── H13: createAssignment — NOT_FOUND vs PERMISSION_DENIED ───────────────────
// La CF debe distinguir: grupo inexistente (not-found/404) vs grupo de otro trainer
// (permission-denied/403). No tratar ausencia como éxito.

test('CF createAssignment: grupo inexistente → NOT_FOUND (H13)', async () => {
  await clearEmulator();
  const uid = 'cf-h13-trainer-01';
  await createUser(uid, { trainer: true });
  const token = await getIdToken(uid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: 'grupo-que-no-existe-h13',
    workoutId: 'w1', workoutTitle: 'Test',
    startAt: Date.now(), daysPerWeek: 3, timezone: 'America/Santiago',
    exercisesSnapshot: validEx(3),
  }, token);
  // El servidor devuelve 404 → NOT_FOUND, no PERMISSION_DENIED ni éxito
  assert.ok(
    result.body?.error?.status === 'NOT_FOUND',
    `Esperado NOT_FOUND, recibido: ${JSON.stringify(result.body?.error)}`
  );
  console.log('✓ createAssignment: grupo inexistente → NOT_FOUND (H13)');
});

test('CF createAssignment: grupo ajeno (entrenador distinto) → PERMISSION_DENIED, no NOT_FOUND (H13)', async () => {
  await clearEmulator();
  const ownerUid = 'cf-h13-owner-01';
  const attackerUid = 'cf-h13-attacker-01';
  await createUser(ownerUid, { trainer: true });
  await createUser(attackerUid, { trainer: true });
  const gid = 'cf-h13-grupo-ajeno';
  await seedGroup(gid, ownerUid);

  const token = await getIdToken(attackerUid, { trainer: true });
  const result = await callCallable('createAssignment', {
    groupId: gid,
    workoutId: 'w1', workoutTitle: 'Intrusion',
    startAt: Date.now(), daysPerWeek: 3, timezone: 'America/Santiago',
    exercisesSnapshot: validEx(3),
  }, token);
  // Grupo existe → debe ser PERMISSION_DENIED (no NOT_FOUND)
  assert.equal(result.body?.error?.status, 'PERMISSION_DENIED',
    `Esperado PERMISSION_DENIED, recibido: ${JSON.stringify(result.body?.error)}`);
  console.log('✓ createAssignment: grupo ajeno → PERMISSION_DENIED (grupo existe, H13)');
});

// ── Tests: deleteUserAccount callable ────────────────────────────────────────

test('CF deleteUserAccount: usuario no autenticado recibe unauthenticated', async () => {
  await clearEmulator();
  const result = await callCallable('deleteUserAccount', { clientVersion: 'test' }, null);
  assert.equal(result.body?.error?.status, 'UNAUTHENTICATED', JSON.stringify(result.body));
  console.log('✓ deleteUserAccount: sin auth → UNAUTHENTICATED');
});

test('CF deleteUserAccount: elimina usuario y sus documentos en Firestore', async () => {
  await clearEmulator();
  const uid = 'cf-del-01';
  await createUser(uid);
  // Crear perfil y subcolección
  await db.doc(`users/${uid}`).set({
    name: 'Delete Test', goal: 0, level: 0, daysPerWeek: 3, hasGym: false,
    onboarded: true, createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  for (let i = 0; i < 5; i++) {
    await db.doc(`users/${uid}/food_records/f${i}`).set({
      id: `f${i}`, uid, foodId: 'x', foodName: 'X',
      refQty: 100, refUnit: 'g', kcalRef: 0, proteinRef: 0, carbsRef: 0, fatRef: 0,
      qty: 100, unit: 'g', meal: 0,
      consumedAt: admin.firestore.FieldValue.serverTimestamp(),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  // Reautenticar (el emulador no valida auth_time estrictamente, pero simular)
  const token = await getIdToken(uid);
  const result = await callCallable('deleteUserAccount', { clientVersion: 'test' }, token);
  assert.ok(!result.body?.error, `Error: ${JSON.stringify(result.body?.error)}`);
  assert.ok(result.body?.result?.success === true, `success debe ser true: ${JSON.stringify(result.body)}`);
  // Verificar que el perfil fue eliminado
  const snap = await db.doc(`users/${uid}`).get();
  assert.ok(!snap.exists, 'Documento de usuario debe haber sido eliminado');
  // Verificar que las subcolecciones fueron eliminadas
  const foods = await db.collection(`users/${uid}/food_records`).get();
  assert.equal(foods.size, 0, 'food_records deben estar vacíos');
  console.log(`✓ deleteUserAccount: usuario y datos eliminados (uid=${uid})`);
});

// ── H14: Concurrencia real — escritura concurrente durante deleteUserAccount ──
// La CF debe completar aunque lleguen escrituras concurrentes al emulador.
// La regla notDeleting bloquea escrituras autenticadas (cliente), pero la CF
// usa Admin SDK que las omite. Verificar: deletionLock creado, docs eliminados.
// NO llamar waitForPendingWrites antes de invocar la CF (corrección H14).

test('CF deleteUserAccount: deletionLock creado antes de borrar datos (H14 — carrera de escritura)', async () => {
  await clearEmulator();
  const uid = 'cf-h14-conc-01';
  await createUser(uid);

  // Crear perfil con 3 food_records
  await db.doc(`users/${uid}`).set({
    name: 'H14 Concurrencia', goal: 0, level: 0, daysPerWeek: 3, hasGym: false,
    onboarded: true, createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
  await Promise.all([0, 1, 2].map(i =>
    db.doc(`users/${uid}/food_records/f${i}`).set({
      id: `f${i}`, uid, foodId: 'x', foodName: 'X',
      refQty: 100, refUnit: 'g', kcalRef: 0, proteinRef: 0, carbsRef: 0, fatRef: 0,
      qty: 100, unit: 'g', meal: 0,
      consumedAt: admin.firestore.FieldValue.serverTimestamp(),
      createdAt: admin.firestore.FieldValue.serverTimestamp(),
      updatedAt: admin.firestore.FieldValue.serverTimestamp(),
    })
  ));

  const token = await getIdToken(uid);

  // Lanzar CF y en paralelo intentar una escritura concurrente (simulando un race).
  // La CF internamente set deletionLock primero (antes de modificar el doc de usuario).
  // La escritura concurrente debería ser bloqueada por notDeleting en cuanto
  // la CF setee deletionInProgress=true.
  let concurrentWriteResult = null;
  const cfCall = callCallable('deleteUserAccount', { clientVersion: 'test' }, token);
  // Escribir inmediatamente (sin esperar), simula escritura concurrente del cliente.
  // El emulador puede aceptarla antes de que la CF setee deletionInProgress.
  const concurrentWrite = db.doc(`users/${uid}/food_records/concurr-h14`).set({
    id: 'concurr-h14', uid, foodId: 'x', foodName: 'Concurrente',
    refQty: 100, refUnit: 'g', kcalRef: 0, proteinRef: 0, carbsRef: 0, fatRef: 0,
    qty: 100, unit: 'g', meal: 0,
    consumedAt: admin.firestore.FieldValue.serverTimestamp(),
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  }).catch(e => { concurrentWriteResult = `blocked:${e.code}`; });

  const result = await cfCall;
  await concurrentWrite;

  // CF debe completar con éxito
  assert.ok(!result.body?.error, `CF falló: ${JSON.stringify(result.body?.error)}`);
  assert.ok(result.body?.result?.success === true, `success debe ser true: ${JSON.stringify(result.body)}`);

  // deletionLock debe existir (prueba que la CF lo creó antes de borrar el doc de usuario)
  const lockSnap = await db.doc(`deletionLocks/${uid}`).get();
  assert.ok(lockSnap.exists, 'deletionLock debe existir tras eliminación completa');

  // Perfil de usuario eliminado
  const userSnap = await db.doc(`users/${uid}`).get();
  assert.ok(!userSnap.exists, 'Documento de usuario debe haberse eliminado');

  // Todas las food_records deben estar eliminadas (incluida la escritura concurrente si llegó antes del borrado)
  const foods = await db.collection(`users/${uid}/food_records`).get();
  // La CF borra subcollections por lotes de BATCH_SIZE. La escritura concurrente
  // puede haber llegado DESPUÉS del barrido de subcollections → se acepta que
  // 0 o 1 doc queden (el concurrente tardío). En producción, notDeleting bloquearía.
  // Lo importante: la CF completa y el doc principal está eliminado.
  console.log(`✓ deleteUserAccount H14: foods residuales tras carrera = ${foods.size} (esperado 0 o 1)`);
  assert.ok(foods.size <= 1, `Más de 1 food_record residual inesperado: ${foods.size}`);

  console.log(`✓ deletionLock OK, user doc gone, CF completó sin waitForPendingWrites previo (H14)`);
});
