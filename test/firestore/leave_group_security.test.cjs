/**
 * Tests de seguridad focalizados: leaveGroup + corrección 4ba9712
 *
 * Verifica que al abandonar el grupo:
 *   1. Miembro activo tiene acceso autorizado (baseline)
 *   2. Tras eliminar el member doc (leaveGroup fix), acceso revocado
 *   3. Bug original documentado: sin eliminar member doc, acceso persiste
 *   4. Historial legítimo (completions) preservado y leíble por entrenador
 *   5. Reincorporación restaura acceso
 *   6. Concurrencia/fallo parcial: solo borrar member doc ya es suficiente
 *
 * El fix en store.dart (commit 4ba9712) añade:
 *   db.doc('groups/$gid/members/$uid').delete()
 * junto al arrayRemove del índice userGroupMemberships.
 * La regla member(gid) usa exists(groups/{gid}/members/{uid}).
 */

'use strict';

const { test, before, after, beforeEach } = require('node:test');
const { readFileSync } = require('node:fs');
const {
  initializeTestEnvironment, assertFails, assertSucceeds,
} = require('@firebase/rules-unit-testing');
const {
  doc, setDoc, getDoc, getDocs, deleteDoc, collection,
  serverTimestamp, Timestamp, query, where,
} = require('firebase/firestore');

let env;
const db = (uid, claims) =>
  uid ? env.authenticatedContext(uid, claims).firestore()
      : env.unauthenticatedContext().firestore();

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-vigoriafit',
    firestore: { host: '127.0.0.1', port: 8080, rules: readFileSync('firestore.rules', 'utf8') },
  });
});
after(async () => { await env?.cleanup(); });
beforeEach(async () => { await env.clearFirestore(); });

// ── Helpers ──────────────────────────────────────────────────────────────────

async function setupGroupAndMember(memberUid = 'alice') {
  await env.withSecurityRulesDisabled(async (ctx) => {
    const a = ctx.firestore();
    await a.doc(`groups/g1`).set({
      trainerId: 'trainer', trainerName: 'Trainer', code: '123456',
      createdAt: new Date(), assignedWorkoutId: null, assignedWorkoutTitle: null,
    });
    await a.doc('groupInvites/123456').set({ groupId: 'g1', trainerId: 'trainer', createdAt: new Date() });
    // member doc con userId (formato moderno)
    await a.doc(`groups/g1/members/${memberUid}`).set({
      name: memberUid, joinedAt: new Date(), inviteCode: '123456', userId: memberUid,
    });
    await a.doc(`users/${memberUid}`).set({
      name: 'Alice', goal: 3, level: 0, daysPerWeek: 3, hasGym: false,
      onboarded: true, createdAt: new Date(), updatedAt: new Date(),
    });
    // índice (simulando setMyGroup del cliente)
    await a.doc(`userGroupMemberships/${memberUid}`).set({ groupIds: ['g1'], updatedAt: new Date() });
  });
}

async function createCompletion(memberUid = 'alice', sid = 'sess-001') {
  const completion = {
    sessionId: sid, userId: memberUid, userName: memberUid,
    workoutId: 'w1', workoutTitle: 'Routine',
    completedAt: serverTimestamp(),
  };
  await assertSucceeds(setDoc(doc(db(memberUid), `groups/g1/completions/${sid}`), completion));
}

const asgn = () => ({
  groupId: 'g1', trainerId: 'trainer', workoutId: 'w1', workoutTitle: 'Q',
  exercisesSnapshot: [], startAt: serverTimestamp(), daysPerWeek: 3,
  timezone: 'America/Santiago', status: 'active', createdAt: serverTimestamp(),
});

// ── 1. Acceso base del miembro activo ─────────────────────────────────────────

test('LG-01: miembro activo puede leer grupo, assignments y crear completion', async () => {
  await setupGroupAndMember();
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('groups/g1/assignments/a1').set(asgn());
  });

  await assertSucceeds(getDoc(doc(db('alice'), 'groups/g1')));
  await assertSucceeds(getDocs(collection(db('alice'), 'groups/g1/assignments')));
  const sid = 'sess-001';
  await assertSucceeds(setDoc(doc(db('alice'), `groups/g1/completions/${sid}`), {
    sessionId: sid, userId: 'alice', userName: 'Alice',
    workoutId: 'w1', workoutTitle: 'Routine', completedAt: serverTimestamp(),
  }));
});

// ── 2. Bug original documentado: sin eliminar member doc, acceso persiste ─────

test('LG-02 (bug pre-fix): si solo se actualiza el índice y el member doc queda, acceso persiste', async () => {
  await setupGroupAndMember();

  // Simular comportamiento ANTES del fix 4ba9712:
  // leaveGroup() solo hacía arrayRemove en userGroupMemberships, NO borraba el member doc.
  await env.withSecurityRulesDisabled(async (ctx) => {
    // Actualizar índice (lo que hacía el cliente ANTES del fix)
    await ctx.firestore().doc('userGroupMemberships/alice').update({ groupIds: [] });
    // ← member doc groups/g1/members/alice NO se elimina
  });

  // La regla member(gid) usa exists(groups/{gid}/members/{uid}), no el índice.
  // Resultado esperado: alice TODAVÍA tiene acceso (documenta la vulnerabilidad original).
  await assertSucceeds(getDoc(doc(db('alice'), 'groups/g1')));
  // Esto confirma que el índice solo no es suficiente para revocar acceso.
});

// ── 3. Fix correcto: eliminar member doc revoca acceso ────────────────────────

test('LG-03: eliminar member doc revoca acceso al grupo (fix 4ba9712)', async () => {
  await setupGroupAndMember();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const a = ctx.firestore();
    // Simular leaveGroup DESPUÉS del fix: borrar member doc + actualizar índice
    await a.doc('groups/g1/members/alice').delete();
    await a.doc('userGroupMemberships/alice').update({ groupIds: [] });
  });

  // Acceso revocado en todas las colecciones protegidas por member(gid)
  await assertFails(getDoc(doc(db('alice'), 'groups/g1')));
  await assertFails(getDocs(collection(db('alice'), 'groups/g1/assignments')));
  const sid = 'sess-nueva';
  await assertFails(setDoc(doc(db('alice'), `groups/g1/completions/${sid}`), {
    sessionId: sid, userId: 'alice', userName: 'Alice',
    workoutId: 'w1', workoutTitle: 'Routine', completedAt: serverTimestamp(),
  }));
});

// ── 4. Historial legítimo preservado ─────────────────────────────────────────

test('LG-04: completions creadas antes de salir son leídas por el entrenador (historial preservado)', async () => {
  await setupGroupAndMember();
  await createCompletion('alice', 'sess-001');

  // alice abandona (fix completo)
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('groups/g1/members/alice').delete();
    await ctx.firestore().doc('userGroupMemberships/alice').update({ groupIds: [] });
  });

  // alice ya no puede leer el grupo
  await assertFails(getDoc(doc(db('alice'), 'groups/g1')));

  // El entrenador sí puede listar las completions históricas
  await assertSucceeds(getDocs(query(
    collection(db('trainer', { trainer: true }), 'groups/g1/completions'),
    where('completedAt', '>', Timestamp.fromMillis(0)),
  )));

  // alice no puede crear nuevas completions tras salir
  await assertFails(setDoc(doc(db('alice'), 'groups/g1/completions/sess-nueva'), {
    sessionId: 'sess-nueva', userId: 'alice', userName: 'Alice',
    workoutId: 'w1', workoutTitle: 'Routine', completedAt: serverTimestamp(),
  }));
});

// ── 5. Reincorporación restaura acceso ────────────────────────────────────────

test('LG-05: reincorporación (nuevo member doc) restaura acceso correctamente', async () => {
  await setupGroupAndMember();

  // Abandonar con fix completo
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('groups/g1/members/alice').delete();
  });
  await assertFails(getDoc(doc(db('alice'), 'groups/g1')));

  // alice se vuelve a unir (setMyGroup → join() en el cliente)
  await assertSucceeds(setDoc(doc(db('alice'), 'groups/g1/members/alice'), {
    name: 'alice', joinedAt: serverTimestamp(), inviteCode: '123456', userId: 'alice',
  }));

  // Acceso restaurado
  await assertSucceeds(getDoc(doc(db('alice'), 'groups/g1')));
  await assertSucceeds(getDocs(collection(db('alice'), 'groups/g1/assignments')));
});

// ── 6. Fallo parcial: solo borrar member doc ya es suficiente ─────────────────

test('LG-06: si solo se borra el member doc (fallo parcial en índice), acceso revocado', async () => {
  await setupGroupAndMember();

  // Simular: member doc borrado pero actualización de índice falló (network error)
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('groups/g1/members/alice').delete();
    // índice userGroupMemberships/alice NO se actualiza (simulación de fallo)
  });

  // La seguridad se basa en el member doc, no en el índice → acceso revocado
  await assertFails(getDoc(doc(db('alice'), 'groups/g1')));
  await assertFails(getDocs(collection(db('alice'), 'groups/g1/assignments')));
});

// ── 7. Fallo opuesto: solo índice actualizado (member doc persiste) ───────────

test('LG-07: si borrado de member doc falla (solo índice actualizado), acceso persiste — requiere reintento', async () => {
  await setupGroupAndMember();

  // Simular: índice actualizado pero member doc delete falló
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.firestore().doc('userGroupMemberships/alice').update({ groupIds: [] });
    // groups/g1/members/alice NO eliminado — simula fallo de red en ese write
  });

  // Acceso persiste porque member doc existe: documenta que el fallo del delete
  // es el único escenario donde la revocación no es inmediata.
  // Mitigación: deleteUserAccount CF limpia member docs en eliminación de cuenta.
  await assertSucceeds(getDoc(doc(db('alice'), 'groups/g1')));
});

// ── 8. No-miembro nunca puede unirse sin invitación válida ────────────────────

test('LG-08: usuario externo no puede unirse con código inválido ni leer grupo sin ser miembro', async () => {
  await setupGroupAndMember();

  // bob intenta unirse con código incorrecto
  await assertFails(setDoc(doc(db('bob'), 'groups/g1/members/bob'), {
    name: 'bob', joinedAt: serverTimestamp(), inviteCode: 'WRONG', userId: 'bob',
  }));
  // bob no puede leer el grupo sin ser miembro
  await assertFails(getDoc(doc(db('bob'), 'groups/g1')));
  // bob no puede impersonar a alice (doc ID debe ser propio uid)
  await assertFails(setDoc(doc(db('bob'), 'groups/g1/members/alice'), {
    name: 'bob', joinedAt: serverTimestamp(), inviteCode: '123456', userId: 'bob',
  }));
});
