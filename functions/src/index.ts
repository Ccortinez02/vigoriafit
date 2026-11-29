/**
 * VigoriaFit — Cloud Functions
 *
 * IMPORTANTE: No desplegar sin autorización del propietario del proyecto.
 * Estas funciones utilizan el SDK Admin, que opera fuera de las reglas de
 * seguridad de Firestore. Revisar y auditar antes de cualquier deploy.
 *
 * Funciones:
 *   - deleteUserAccount: HTTPS callable — elimina todos los datos del usuario
 *     autenticado y su cuenta de Firebase Auth. Idempotente: si ya hay una
 *     eliminación en progreso, reanuda desde donde quedó.
 *   - onUserDeleted: Auth trigger — limpieza residual cuando Auth elimina un
 *     usuario (p.ej., eliminación manual desde consola).
 */

import * as functions from "firebase-functions/v2";
import * as functionsV1 from "firebase-functions";
import * as admin from "firebase-admin";

admin.initializeApp();
const db = admin.firestore();
const auth = admin.auth();

// ── Tipos ─────────────────────────────────────────────────────────────────

interface DeleteRequest {
  /** No se usa en servidor; la identidad viene de request.auth. */
  clientVersion?: string;
}

interface DeleteResult {
  success: boolean;
  message: string;
  docsDeleted: number;
}

/** Colecciones directas bajo users/{uid} que contienen datos del usuario. */
const USER_SUBCOLLECTIONS = [
  "food_records",
  "water_records",
  "weight_history",
  "workout_sessions",
  "private",
];

const BATCH_SIZE = 400;

// ── Estado de eliminación ──────────────────────────────────────────────────

type DeletionPhase =
  | "started"
  | "subcollections"
  | "completions"
  | "memberships"
  | "trainer_groups"
  | "invites"
  | "user_doc"
  | "auth"
  | "done";

interface DeletionState {
  deletionInProgress: boolean;
  deletionPhase: DeletionPhase;
  deletionStartedAt: admin.firestore.FieldValue;
  deletionRequestedBy: string;
}

async function getDeletionState(
  uid: string
): Promise<{ exists: boolean; phase: DeletionPhase | null }> {
  const snap = await db.collection("users").doc(uid).get();
  if (!snap.exists) return { exists: false, phase: null };
  const data = snap.data()!;
  if (!data.deletionInProgress) return { exists: true, phase: null };
  return { exists: true, phase: data.deletionPhase as DeletionPhase ?? "started" };
}

async function setPhase(uid: string, phase: DeletionPhase): Promise<void> {
  await db.collection("users").doc(uid).update({
    deletionPhase: phase,
    deletionLastUpdatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
}

// ── Helpers ──────────────────────────────────────────────────────────────

async function deleteSubcollection(
  ref: FirebaseFirestore.CollectionReference
): Promise<number> {
  let deleted = 0;
  // eslint-disable-next-line no-constant-condition
  while (true) {
    const snap = await ref.limit(BATCH_SIZE).get();
    if (snap.empty) break;
    const batch = db.batch();
    snap.docs.forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
    deleted += snap.docs.length;
  }
  return deleted;
}

async function deleteUserCompletions(uid: string): Promise<number> {
  const snap = await db
    .collectionGroup("completions")
    .where("userId", "==", uid)
    .get();
  if (snap.empty) return 0;
  let deleted = 0;
  for (let i = 0; i < snap.docs.length; i += BATCH_SIZE) {
    const batch = db.batch();
    snap.docs.slice(i, i + BATCH_SIZE).forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
    deleted += Math.min(BATCH_SIZE, snap.docs.length - i);
  }
  return deleted;
}

async function deleteUserMemberships(uid: string): Promise<number> {
  const snap = await db
    .collectionGroup("members")
    .where(admin.firestore.FieldPath.documentId(), "==", uid)
    .get();
  if (snap.empty) return 0;
  const batch = db.batch();
  snap.docs.forEach((doc) => batch.delete(doc.ref));
  await batch.commit();
  return snap.docs.length;
}

/**
 * Archiva los grupos del entrenador eliminado.
 * Decisión autorizada:
 *   - No eliminar grupos automáticamente.
 *   - Marcar trainerDeleted:true + archivar.
 *   - Eliminar trainerId del grupo para cortar acceso del trainer.
 *   - Bloquear nuevas operaciones de administración (el cliente lo comprueba).
 *   - Los historiales legítimos de alumnos se conservan (completions, etc.).
 */
async function archiveTrainerGroups(uid: string): Promise<string[]> {
  const snap = await db
    .collection("groups")
    .where("trainerId", "==", uid)
    .get();
  if (snap.empty) return [];
  const groupIds: string[] = [];
  for (const groupDoc of snap.docs) {
    groupIds.push(groupDoc.id);
    await groupDoc.ref.update({
      trainerDeleted: true,
      trainerDeletedAt: admin.firestore.FieldValue.serverTimestamp(),
      archivedAt: admin.firestore.FieldValue.serverTimestamp(),
      archived: true,
      // Limpiamos trainerId para que el trainer eliminado no pueda recuperar acceso.
      trainerId: "deleted",
      trainerName: "[entrenador eliminado]",
    });
    functions.logger.info(
      `  group ${groupDoc.id} archived (trainerDeleted, archived=true)`
    );
  }
  return groupIds;
}

async function deleteUserGroupInvites(uid: string): Promise<number> {
  // Busca por trainerId original; si ya fue archivado el grupo, los invites
  // siguen teniendo el trainerId original.
  const snap = await db
    .collection("groupInvites")
    .where("trainerId", "==", uid)
    .get();
  if (snap.empty) return 0;
  const batch = db.batch();
  snap.docs.forEach((doc) => batch.delete(doc.ref));
  await batch.commit();
  return snap.docs.length;
}

// ── Validación R3 completa (índices 5-29 no cubiertos por Firestore Rules) ──

function isValidExerciseElement(e: unknown): boolean {
  if (!e || typeof e !== "object") return false;
  const ex = e as Record<string, unknown>;
  const allowed = new Set(["id", "name", "sets", "reps", "restSecs", "notes"]);
  const required = ["id", "name", "sets"];
  if (!required.every((k) => k in ex)) return false;
  if (!Object.keys(ex).every((k) => allowed.has(k))) return false;
  if (typeof ex.id !== "string" || (ex.id as string).length > 128) return false;
  if (typeof ex.name !== "string" || (ex.name as string).length < 1) return false;
  if (typeof ex.sets !== "number" || !Number.isInteger(ex.sets) || ex.sets < 1 || ex.sets > 50) return false;
  if ("reps" in ex && (typeof ex.reps !== "number" || !Number.isInteger(ex.reps) || (ex.reps as number) < 1)) return false;
  if ("restSecs" in ex && (typeof ex.restSecs !== "number" || !Number.isInteger(ex.restSecs) || (ex.restSecs as number) < 0)) return false;
  if ("notes" in ex && (typeof ex.notes !== "string" || (ex.notes as string).length > 500)) return false;
  return true;
}

/**
 * Trigger Firestore: valida todos los ejercicios de una asignación (índices 0-29).
 * Complementa las Firestore Security Rules que solo cubren índices 0-4 por el
 * límite de 1000 expresiones del evaluador. Si la validación falla, el documento
 * es eliminado inmediatamente.
 */
export const validateAssignment = functionsV1
  .region("us-central1")
  .firestore.document("groups/{gid}/assignments/{aid}")
  .onCreate(async (snap, context) => {
    const data = snap.data();
    const exercises: unknown[] = data?.exercisesSnapshot ?? [];

    if (!Array.isArray(exercises) || exercises.length > 30) {
      functions.logger.warn(`validateAssignment: lista inválida gid=${context.params.gid} aid=${context.params.aid} len=${exercises.length}`);
      await snap.ref.delete();
      return;
    }

    for (let i = 5; i < exercises.length; i++) {
      if (!isValidExerciseElement(exercises[i])) {
        functions.logger.warn(`validateAssignment: ejercicio inválido en índice ${i} gid=${context.params.gid} aid=${context.params.aid}`);
        await snap.ref.delete();
        return;
      }
    }

    functions.logger.info(`validateAssignment: OK gid=${context.params.gid} aid=${context.params.aid} exercises=${exercises.length}`);
  });

// ── Función principal: HTTPS callable ────────────────────────────────────

export const deleteUserAccount = functions.https.onCall<
  DeleteRequest,
  Promise<DeleteResult>
>(
  {
    region: "us-central1",
    enforceAppCheck: false, // Cambiar a true cuando App Check esté activo.
    timeoutSeconds: 540,    // 9 min; eliminar 400+ docs puede tardar.
  },
  async (request) => {
    if (!request.auth) {
      throw new functions.https.HttpsError(
        "unauthenticated",
        "Debes iniciar sesión para eliminar tu cuenta."
      );
    }
    const uid = request.auth.uid;

    // Verificar reautenticación reciente (<5 minutos).
    const authTime = request.auth.token.auth_time;
    const fiveMinutesAgo = Math.floor(Date.now() / 1000) - 5 * 60;
    if (authTime < fiveMinutesAgo) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "Se requiere reautenticación reciente (menos de 5 minutos)."
      );
    }

    functions.logger.info(`deleteUserAccount: uid=${uid}`);

    // Idempotencia: leer estado persistente.
    const { phase } = await getDeletionState(uid);
    const isResume = phase !== null;

    if (isResume) {
      functions.logger.info(
        `deleteUserAccount: resumiendo desde fase '${phase}' uid=${uid}`
      );
    }

    try {
      const userRef = db.collection("users").doc(uid);
      let totalDeleted = 0;

      // Fase 1: Marcar inicio (idempotente: si ya está marcado, no tocar).
      if (!isResume || phase === "started") {
        if (!isResume) {
          const state: DeletionState = {
            deletionInProgress: true,
            deletionPhase: "started",
            deletionStartedAt: admin.firestore.FieldValue.serverTimestamp(),
            deletionRequestedBy: uid,
          };
          // Usar merge para no sobreescribir datos del perfil antes de borrarlos.
          await userRef.set(state, { merge: true });
        }
        await setPhase(uid, "subcollections");
      }

      // Fase 2: Eliminar subcolecciones directas.
      if (!isResume || ["subcollections","completions","memberships","trainer_groups","invites","user_doc","auth"].includes(phase!)) {
        if (!isResume || phase === "subcollections") {
          for (const col of USER_SUBCOLLECTIONS) {
            const n = await deleteSubcollection(userRef.collection(col));
            totalDeleted += n;
            functions.logger.info(`  ${col}: ${n} docs`);
          }
          await setPhase(uid, "completions");
        }

        // Fase 3: Completions en grupos ajenos.
        if (!isResume || ["completions","memberships","trainer_groups","invites","user_doc","auth"].includes(phase!)) {
          if (!isResume || phase === "completions") {
            const n = await deleteUserCompletions(uid);
            totalDeleted += n;
            functions.logger.info(`  completions: ${n} docs`);
            await setPhase(uid, "memberships");
          }

          // Fase 4: Membresías.
          if (!isResume || ["memberships","trainer_groups","invites","user_doc","auth"].includes(phase!)) {
            if (!isResume || phase === "memberships") {
              const n = await deleteUserMemberships(uid);
              totalDeleted += n;
              functions.logger.info(`  memberships: ${n}`);
              await setPhase(uid, "trainer_groups");
            }

            // Fase 5: Archivar grupos del trainer.
            if (!isResume || ["trainer_groups","invites","user_doc","auth"].includes(phase!)) {
              if (!isResume || phase === "trainer_groups") {
                const groups = await archiveTrainerGroups(uid);
                if (groups.length > 0) {
                  functions.logger.warn(`  ${groups.length} grupos archivados`);
                }
                await setPhase(uid, "invites");
              }

              // Fase 6: Invitaciones.
              if (!isResume || ["invites","user_doc","auth"].includes(phase!)) {
                if (!isResume || phase === "invites") {
                  const n = await deleteUserGroupInvites(uid);
                  totalDeleted += n;
                  functions.logger.info(`  invites: ${n}`);
                  await setPhase(uid, "user_doc");
                }

                // Fase 7: Documento raíz.
                if (!isResume || ["user_doc","auth"].includes(phase!)) {
                  if (!isResume || phase === "user_doc") {
                    await userRef.delete();
                    totalDeleted += 1;
                    functions.logger.info(`  user doc deleted`);
                    // No llamamos setPhase aquí porque el doc ya no existe.
                  }

                  // Fase 8: Eliminar de Firebase Auth.
                  await auth.deleteUser(uid).catch((err) => {
                    // Si ya fue eliminado (p.ej. por onUserDeleted), ignorar.
                    if (err.code === "auth/user-not-found") return;
                    throw err;
                  });
                  functions.logger.info(`deleteUserAccount: completado uid=${uid}`);
                }
              }
            }
          }
        }
      }

      return {
        success: true,
        message: "Cuenta eliminada correctamente.",
        docsDeleted: totalDeleted,
      };
    } catch (err) {
      functions.logger.error(`deleteUserAccount: error uid=${uid}`, err);
      // El estado deletionInProgress queda en Firestore para permitir reintento.
      throw new functions.https.HttpsError(
        "internal",
        "Error parcial en la eliminación. Reintenta para continuar desde donde quedó."
      );
    }
  }
);

// ── Auth trigger: limpieza residual ──────────────────────────────────────

export const onUserDeleted = functionsV1.auth.user().onDelete(async (user) => {
  const uid = user.uid;
  functions.logger.info(`onUserDeleted: limpieza residual uid=${uid}`);

  const userRef = db.collection("users").doc(uid);
  const snap = await userRef.get();

  if (!snap.exists) {
    functions.logger.info(`onUserDeleted: sin datos residuales uid=${uid}`);
    return;
  }

  for (const col of USER_SUBCOLLECTIONS) {
    const n = await deleteSubcollection(userRef.collection(col));
    if (n > 0) {
      functions.logger.info(`onUserDeleted: ${n} residual docs from ${col}`);
    }
  }

  await deleteUserCompletions(uid);
  await deleteUserMemberships(uid);
  await userRef.delete().catch(() => {});

  functions.logger.info(`onUserDeleted: limpieza completada uid=${uid}`);
});
