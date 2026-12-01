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
import { Timestamp, FieldValue } from "firebase-admin/firestore";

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
  deletionStartedAt: FieldValue;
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
    deletionLastUpdatedAt: FieldValue.serverTimestamp(),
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
  // 1. Membresías modernas: documentos con campo userId == uid.
  const modernSnap = await db.collectionGroup("members").where("userId", "==", uid).get();

  // 2. Membresías históricas: el doc ID es el UID pero sin campo userId.
  //    Se usa un índice persistente en userGroupMemberships/{uid} que el cliente
  //    mantiene al unirse a grupos. Permite eliminar por ruta explícita.
  const indexRef = db.collection("userGroupMemberships").doc(uid);
  const indexSnap = await indexRef.get();
  const historicalGroupIds: string[] = indexSnap.exists
    ? ((indexSnap.data()?.groupIds as string[]) ?? [])
    : [];

  // Deduplicar por ruta completa para evitar doble-delete en caso de solapamiento.
  const toDelete = new Map<string, FirebaseFirestore.DocumentReference>();
  modernSnap.docs.forEach((doc) => toDelete.set(doc.ref.path, doc.ref));
  for (const gid of historicalGroupIds) {
    const ref = db.collection("groups").doc(gid).collection("members").doc(uid);
    toDelete.set(ref.path, ref);
  }
  // Eliminar también el índice en sí.
  if (indexSnap.exists) toDelete.set(indexRef.path, indexRef);

  if (toDelete.size === 0) return 0;

  const refs = [...toDelete.values()];
  for (let i = 0; i < refs.length; i += BATCH_SIZE) {
    const batch = db.batch();
    refs.slice(i, i + BATCH_SIZE).forEach((ref) => batch.delete(ref));
    await batch.commit();
  }
  return toDelete.size;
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
      trainerDeletedAt: FieldValue.serverTimestamp(),
      archivedAt: FieldValue.serverTimestamp(),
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
  const allowed = new Set(["id", "name", "sets", "reps", "restSecs", "notes", "setsStr", "trackingType"]);
  const required = ["id", "name", "sets"];
  if (!required.every((k) => k in ex)) return false;
  if (!Object.keys(ex).every((k) => allowed.has(k))) return false;
  if (typeof ex.id !== "string" || (ex.id as string).length > 128) return false;
  if (typeof ex.name !== "string" || (ex.name as string).length < 1) return false;
  if (typeof ex.sets !== "number" || !Number.isInteger(ex.sets) || ex.sets < 1 || ex.sets > 50) return false;
  if ("reps" in ex && (typeof ex.reps !== "number" || !Number.isInteger(ex.reps) || (ex.reps as number) < 1)) return false;
  if ("restSecs" in ex && (typeof ex.restSecs !== "number" || !Number.isInteger(ex.restSecs) || (ex.restSecs as number) < 0)) return false;
  if ("notes" in ex && (typeof ex.notes !== "string" || (ex.notes as string).length > 500)) return false;
  if ("setsStr" in ex && (typeof ex.setsStr !== "string" || (ex.setsStr as string).length > 100)) return false;
  if ("trackingType" in ex && (typeof ex.trackingType !== "number" || !Number.isInteger(ex.trackingType) || (ex.trackingType as number) < 0 || (ex.trackingType as number) > 2)) return false;
  return true;
}

// ── Callable R3: crea asignaciones con validación previa (todos los ejercicios) ──

interface CreateAssignmentRequest {
  groupId: string;
  workoutId: string;
  workoutTitle: string;
  exercisesSnapshot: unknown[];
  startAt: number;   // milliseconds since epoch
  endAt?: number;
  daysPerWeek: number;
  timezone: string;
}

interface CreateAssignmentResult {
  assignmentId: string;
}

/**
 * HTTPS callable: valida y persiste una asignación de entrenamiento.
 *
 * La validación ocurre ANTES de escribir en Firestore.
 * Las Firestore Security Rules bloquean creates directos del cliente
 * (allow create: if false), de modo que sólo esta callable puede crear
 * asignaciones — el Admin SDK que usa aquí omite las reglas.
 *
 * Verifica: autenticación, claim trainer, propiedad del grupo, estado
 * del grupo (no archivado), estado de cuenta (no en eliminación), y
 * todos los ejercicios (índices 0-29, subsana el límite de expresiones
 * del evaluador de Firestore Rules que sólo cubre 0-4).
 */
export const createAssignment = functions.https.onCall<
  CreateAssignmentRequest,
  Promise<CreateAssignmentResult>
>(
  {
    region: "us-central1",
    enforceAppCheck: false,
    timeoutSeconds: 60,
  },
  async (request) => {
    // 1. Autenticación obligatoria
    if (!request.auth) {
      throw new functions.https.HttpsError(
        "unauthenticated",
        "Debes iniciar sesión para crear asignaciones."
      );
    }
    const uid = request.auth.uid;

    // 2. Claim trainer
    if (!request.auth.token.trainer) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "Solo entrenadores pueden crear asignaciones."
      );
    }

    // 3. Validar campos básicos del payload
    const d = request.data;
    if (!d.groupId || typeof d.groupId !== "string" || d.groupId.length > 128) {
      throw new functions.https.HttpsError("invalid-argument", "groupId inválido.");
    }
    if (!d.workoutId || typeof d.workoutId !== "string" || d.workoutId.length > 128) {
      throw new functions.https.HttpsError("invalid-argument", "workoutId inválido.");
    }
    if (!d.workoutTitle || typeof d.workoutTitle !== "string" || d.workoutTitle.length > 200) {
      throw new functions.https.HttpsError("invalid-argument", "workoutTitle inválido.");
    }
    if (typeof d.startAt !== "number" || !Number.isFinite(d.startAt)) {
      throw new functions.https.HttpsError("invalid-argument", "startAt inválido.");
    }
    if (d.endAt !== undefined && (typeof d.endAt !== "number" || !Number.isFinite(d.endAt))) {
      throw new functions.https.HttpsError("invalid-argument", "endAt inválido.");
    }
    if (d.endAt !== undefined && d.endAt <= d.startAt) {
      throw new functions.https.HttpsError("invalid-argument", "endAt debe ser posterior a startAt.");
    }
    if (typeof d.daysPerWeek !== "number" || d.daysPerWeek < 1 || d.daysPerWeek > 7) {
      throw new functions.https.HttpsError("invalid-argument", "daysPerWeek debe estar entre 1 y 7.");
    }
    if (!d.timezone || typeof d.timezone !== "string" || d.timezone.length > 64) {
      throw new functions.https.HttpsError("invalid-argument", "timezone inválido.");
    }

    // 4. Validar ejercicios (R3: todos los índices 0-29)
    const exercises = d.exercisesSnapshot;
    if (!Array.isArray(exercises) || exercises.length < 1 || exercises.length > 30) {
      throw new functions.https.HttpsError(
        "invalid-argument",
        `exercisesSnapshot debe tener entre 1 y 30 elementos (recibidos: ${Array.isArray(exercises) ? exercises.length : "no-array"}).`
      );
    }
    for (let i = 0; i < exercises.length; i++) {
      if (!isValidExerciseElement(exercises[i])) {
        throw new functions.https.HttpsError(
          "invalid-argument",
          `Ejercicio inválido en índice ${i}.`
        );
      }
    }

    // 5. Verificar existencia y propiedad del grupo (coordinado en transacción)
    const groupRef = db.doc(`groups/${d.groupId}`);
    const userRef = db.doc(`users/${uid}`);
    const [groupSnap, userSnap] = await Promise.all([
      groupRef.get(),
      userRef.get(),
    ]);

    if (!groupSnap.exists) {
      throw new functions.https.HttpsError("not-found", "Grupo no encontrado.");
    }
    const group = groupSnap.data()!;
    if (group.trainerId !== uid) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "No eres el entrenador de este grupo."
      );
    }
    if (group.archived || group.trainerDeleted) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "El grupo está archivado y no acepta nuevas asignaciones."
      );
    }

    // 6. Verificar que la cuenta no esté en proceso de eliminación
    if (userSnap.exists && userSnap.data()?.deletionInProgress) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "La cuenta está en proceso de eliminación."
      );
    }

    // 7. Escribir con Admin SDK (omite Firestore Rules)
    const docRef = db.collection(`groups/${d.groupId}/assignments`).doc();
    const docData: Record<string, unknown> = {
      groupId: d.groupId,
      trainerId: uid,
      workoutId: d.workoutId,
      workoutTitle: d.workoutTitle,
      exercisesSnapshot: exercises,
      startAt: Timestamp.fromMillis(d.startAt),
      daysPerWeek: d.daysPerWeek,
      timezone: d.timezone,
      status: "active",
      createdAt: FieldValue.serverTimestamp(),
    };
    if (d.endAt !== undefined) {
      docData.endAt = Timestamp.fromMillis(d.endAt);
    }
    await docRef.set(docData);
    functions.logger.info(
      `createAssignment: OK uid=${uid} gid=${d.groupId} aid=${docRef.id} exercises=${exercises.length}`
    );

    return { assignmentId: docRef.id };
  }
);

/**
 * Trigger Firestore (capa defensiva): valida ejercicios de asignaciones recién
 * creadas (índices 0-29). Con la callable createAssignment bloqueando creates
 * directos en Firestore Rules (allow create: if false), este trigger sólo
 * dispararía para escrituras via Admin SDK externas a la callable.
 * Mantiene la capa de eliminación post-creación como seguridad adicional.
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

    for (let i = 0; i < exercises.length; i++) {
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
          // Escribir lock permanente ANTES de modificar el doc de usuario.
          // Sobrevive la eliminación del doc raíz; bloquea recreación de perfil
          // mediante reglas de Firestore (notDeleting comprueba esta colección).
          await db.collection("deletionLocks").doc(uid).set({
            createdAt: FieldValue.serverTimestamp(),
            requestedBy: uid,
          });
          const state: DeletionState = {
            deletionInProgress: true,
            deletionPhase: "started",
            deletionStartedAt: FieldValue.serverTimestamp(),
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

  // Asegurar que el lock permanente existe aunque deleteUserAccount no lo haya creado.
  await db.collection("deletionLocks").doc(uid).set({
    createdAt: FieldValue.serverTimestamp(),
    source: "auth_trigger",
  }, { merge: true });

  const userRef = db.collection("users").doc(uid);

  // Limpiar subcolecciones siempre, independientemente de si el doc raíz existe.
  // Si el usuario eliminó su doc raíz directamente antes de que la CF corriera,
  // pueden quedar subcolecciones huérfanas que hay que limpiar igualmente.
  let total = 0;
  for (const col of USER_SUBCOLLECTIONS) {
    const n = await deleteSubcollection(userRef.collection(col));
    total += n;
    if (n > 0) {
      functions.logger.info(`onUserDeleted: ${n} residual docs from ${col}`);
    }
  }

  await deleteUserCompletions(uid);
  await deleteUserMemberships(uid);
  await userRef.delete().catch(() => {});

  functions.logger.info(`onUserDeleted: limpieza completada uid=${uid} total=${total}`);
});
