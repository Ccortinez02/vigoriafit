#!/usr/bin/env node
/**
 * admin_trainer_role.js — Gestión del custom claim `trainer` en Firebase Auth.
 *
 * USO:
 *   node scripts/admin_trainer_role.js --project <projectId> assign  <uid>
 *   node scripts/admin_trainer_role.js --project <projectId> revoke  <uid>
 *   node scripts/admin_trainer_role.js --project <projectId> query   <uid>
 *   node scripts/admin_trainer_role.js --project <projectId> list-trainers
 *
 * CREDENCIALES:
 *   Requiere la variable de entorno GOOGLE_APPLICATION_CREDENTIALS apuntando
 *   a un archivo de cuenta de servicio con permisos de Firebase Auth Admin.
 *   Nunca incluir credenciales en este archivo ni en el repositorio.
 *
 *   Ejemplo:
 *     export GOOGLE_APPLICATION_CREDENTIALS=/ruta/segura/serviceAccount.json
 *     node scripts/admin_trainer_role.js --project vigoria-fe224 assign uid123
 *
 * SEGURIDAD:
 *   - Se muestra el projectId activo antes de cualquier operación destructiva.
 *   - Se pide confirmación si --yes no fue pasado como argumento.
 *   - Solo modifica el claim `trainer`; los demás claims se conservan.
 *   - No toca usuarios de producción sin autorización explícita del propietario.
 */

'use strict';

const admin = require('firebase-admin');
const readline = require('readline');

// ── Argparse mínimo ──────────────────────────────────────────────────────────

function parseArgs(argv) {
  const args = argv.slice(2);
  const opts = { project: null, yes: false, command: null, uid: null };

  for (let i = 0; i < args.length; i++) {
    if (args[i] === '--project' && args[i + 1]) {
      opts.project = args[++i];
    } else if (args[i] === '--yes' || args[i] === '-y') {
      opts.yes = true;
    } else if (!opts.command) {
      opts.command = args[i];
    } else if (!opts.uid) {
      opts.uid = args[i];
    }
  }
  return opts;
}

function usage() {
  console.error(`
Uso:
  node scripts/admin_trainer_role.js --project <projectId> <comando> [uid]

Comandos:
  assign  <uid>     Asigna trainer:true al usuario (conserva otros claims)
  revoke  <uid>     Revoca el claim trainer del usuario
  query   <uid>     Muestra los custom claims del usuario
  list-trainers     Lista hasta 1000 usuarios con trainer:true

Opciones:
  --project <id>    ID del proyecto Firebase (obligatorio)
  --yes, -y         No pedir confirmación en operaciones destructivas
`);
  process.exit(1);
}

// ── Inicialización segura ────────────────────────────────────────────────────

function initApp(projectId) {
  if (!process.env.GOOGLE_APPLICATION_CREDENTIALS) {
    console.error(
      'ERROR: Define GOOGLE_APPLICATION_CREDENTIALS antes de ejecutar este script.\n' +
      '  export GOOGLE_APPLICATION_CREDENTIALS=/ruta/serviceAccount.json'
    );
    process.exit(1);
  }
  return admin.initializeApp({
    credential: admin.credential.applicationDefault(),
    projectId,
  });
}

// ── Confirmación interactiva ─────────────────────────────────────────────────

async function confirm(question) {
  const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
  return new Promise((resolve) => {
    rl.question(`${question} [s/N] `, (answer) => {
      rl.close();
      resolve(answer.trim().toLowerCase() === 's');
    });
  });
}

// ── Operaciones ──────────────────────────────────────────────────────────────

async function assignTrainer(auth, uid, yes, projectId) {
  const user = await auth.getUser(uid);
  const existing = user.customClaims ?? {};

  if (existing.trainer === true) {
    console.log(`✓ El usuario ${uid} ya tiene trainer:true. Sin cambios.`);
    return;
  }

  console.log(`Proyecto : ${projectId}`);
  console.log(`Usuario  : ${uid} (${user.email ?? 'sin email'})`);
  console.log(`Claims actuales: ${JSON.stringify(existing)}`);
  console.log(`Claims nuevos  : ${JSON.stringify({ ...existing, trainer: true })}`);

  if (!yes) {
    const ok = await confirm('¿Asignar trainer:true?');
    if (!ok) { console.log('Operación cancelada.'); return; }
  }

  await auth.setCustomUserClaims(uid, { ...existing, trainer: true });
  console.log(`✓ trainer:true asignado a ${uid}.`);
  console.log('  NOTA: El token del usuario se actualizará en su próximo login o refresh.');
}

async function revokeTrainer(auth, uid, yes, projectId) {
  const user = await auth.getUser(uid);
  const existing = user.customClaims ?? {};

  if (!existing.trainer) {
    console.log(`✓ El usuario ${uid} no tiene el claim trainer. Sin cambios.`);
    return;
  }

  const updated = { ...existing };
  delete updated.trainer;

  console.log(`Proyecto : ${projectId}`);
  console.log(`Usuario  : ${uid} (${user.email ?? 'sin email'})`);
  console.log(`Claims actuales: ${JSON.stringify(existing)}`);
  console.log(`Claims nuevos  : ${JSON.stringify(updated)}`);

  if (!yes) {
    const ok = await confirm('¿Revocar claim trainer?');
    if (!ok) { console.log('Operación cancelada.'); return; }
  }

  await auth.setCustomUserClaims(uid, Object.keys(updated).length ? updated : null);
  console.log(`✓ Claim trainer revocado de ${uid}.`);
  console.log('  NOTA: El token del usuario se actualizará en su próximo login o refresh.');
}

async function queryUser(auth, uid) {
  const user = await auth.getUser(uid);
  console.log(`UID     : ${user.uid}`);
  console.log(`Email   : ${user.email ?? '(sin email)'}`);
  console.log(`Claims  : ${JSON.stringify(user.customClaims ?? {})}`);
  console.log(`Trainer : ${(user.customClaims ?? {}).trainer === true ? 'SÍ' : 'NO'}`);
}

async function listTrainers(auth) {
  let pageToken;
  const trainers = [];

  do {
    const result = await auth.listUsers(1000, pageToken);
    for (const user of result.users) {
      if ((user.customClaims ?? {}).trainer === true) {
        trainers.push({ uid: user.uid, email: user.email ?? '(sin email)' });
      }
    }
    pageToken = result.pageToken;
  } while (pageToken);

  if (trainers.length === 0) {
    console.log('No hay usuarios con trainer:true en este proyecto.');
  } else {
    console.log(`Entrenadores (${trainers.length}):`);
    for (const t of trainers) {
      console.log(`  ${t.uid}  ${t.email}`);
    }
  }
}

// ── Main ─────────────────────────────────────────────────────────────────────

async function main() {
  const opts = parseArgs(process.argv);

  if (!opts.project) {
    console.error('ERROR: --project <projectId> es obligatorio.');
    usage();
  }
  if (!opts.command) usage();

  const app = initApp(opts.project);
  const auth = admin.auth(app);

  try {
    switch (opts.command) {
      case 'assign':
        if (!opts.uid) { console.error('ERROR: assign requiere <uid>.'); usage(); }
        await assignTrainer(auth, opts.uid, opts.yes, opts.project);
        break;
      case 'revoke':
        if (!opts.uid) { console.error('ERROR: revoke requiere <uid>.'); usage(); }
        await revokeTrainer(auth, opts.uid, opts.yes, opts.project);
        break;
      case 'query':
        if (!opts.uid) { console.error('ERROR: query requiere <uid>.'); usage(); }
        await queryUser(auth, opts.uid);
        break;
      case 'list-trainers':
        await listTrainers(auth);
        break;
      default:
        console.error(`ERROR: Comando desconocido: ${opts.command}`);
        usage();
    }
  } finally {
    await app.delete();
  }
}

main().catch((err) => {
  console.error('ERROR:', err.message ?? err);
  process.exit(1);
});
