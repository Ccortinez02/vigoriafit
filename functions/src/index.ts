/**
 * VigoriaFit — Cloud Functions
 *
 * IMPORTANTE: No desplegar sin autorización del propietario del proyecto.
 * Estas funciones utilizan el SDK Admin, que opera fuera de las reglas de
 * seguridad de Firestore. Revisar y auditar antes de cualquier deploy.
 *
 * Funciones:
 *   - deleteUserAccount: HTTPS callable — elimina todos los datos del usuario
 *     autenticado y su cuenta de Firebase Auth.
 *   - onUserDeleted: Auth trigger — limpieza residual cuando Auth elimina un
 *     usuario (p.ej., eliminación manual desde consola).
 */

import * as functions from "firebase-functions/v2";
import * as admin from "firebase-admin";

admin.initializeApp();
const db = admin.firestore();
const auth = admin.auth();

// ── Tipos ─────────────────────────────────────────────────────────────────

interface DeleteRequest {
  /** Token de reautenticación reciente (<5 min) enviado por el cliente. */
  recentAuthToken: string;
}

interface DeleteResult {
  success: boolean;
  message: string;
}

/** Colecciones directas bajo users/{uid} que contienen datos del usuario. */
const USER_SUBCOLLECTIONS = [
  "food_records",
  "water_records",
  "weight_history",
  "workout_sessions",
  "private",
];

const BATCH_SIZE = 400; // Firestore: máximo 500 ops por batch; usamos 400 con margen.

// ── Helpers ──────────────────────────────────────────────────────────────

/**
 * Elimina todos los documentos de una subcolección en lotes de BATCH_SIZE.
 * Idempotente: si ya no existen documentos, no hace nada.
 */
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

/**
 * Elimina los completions del usuario en TODOS los grupos (no solo el suyo).
 * Requiere una query de colección-grupo (collectionGroup).
 * Las reglas de Firestore impiden que el cliente elimine completions en
 * grupos ajenos; esta función lo hace con privilegio admin.
 */
async function deleteUserCompletions(uid: string): Promise<number> {
  const snap = await db
    .collectionGroup("completions")
    .where("userId", "==", uid)
    .get();
  if (snap.empty) return 0;
  let deleted = 0;
  // Procesar en lotes para evitar superar el límite de batch.
  for (let i = 0; i < snap.docs.length; i += BATCH_SIZE) {
    const batch = db.batch();
    snap.docs.slice(i, i + BATCH_SIZE).forEach((doc) => batch.delete(doc.ref));
    await batch.commit();
    deleted += Math.min(BATCH_SIZE, snap.docs.length - i);
  }
  return deleted;
}

/**
 * Elimina las membresías del usuario en todos los grupos.
 * El cliente solo puede eliminar la membresía del grupo actual (_groupId);
 * esta función limpia todas.
 */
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
 * Gestión de grupos donde el usuario es trainer.
 * DECISIÓN PENDIENTE: no se eliminan grupos automáticamente.
 * Se registra en Firestore un marcador de "trainer eliminado" para que
 * un proceso de transferencia/archivado posterior pueda actuar.
 * Esta decisión destructiva requiere aprobación antes del deploy.
 */
async function handleTrainerGroups(uid: string): Promise<string[]> {
  const snap = await db
    .collection("groups")
    .where("trainerId", "==", uid)
    .get();
  if (snap.empty) return [];
  const groupIds: string[] = [];
  for (const doc of snap.docs) {
    groupIds.push(doc.id);
    // Marcar como "entrenador eliminado" sin borrar el grupo ni sus alumnos.
    // Un proceso manual o automático deberá transferir o archivar el grupo.
    await doc.ref.update({
      trainerDeleted: true,
      trainerDeletedAt: admin.firestore.FieldValue.serverTimestamp(),
    });
  }
  return groupIds;
}

/**
 * Elimina los groupInvites creados por el usuario.
 * Los invites son globales (colección /groupInvites) y el cliente no puede
 * listarlos ni eliminarlos (allow list: false en reglas).
 */
async function deleteUserGroupInvites(uid: string): Promise<number> {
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

// ── Función principal: HTTPS callable ────────────────────────────────────

export const deleteUserAccount = functions.https.onCall<
  DeleteRequest,
  DeleteResult
>(
  {
    region: "us-central1",
    // Requiere que el llamador esté autenticado.
    enforceAppCheck: false, // Cambiar a true cuando App Check esté activo.
  },
  async (request) => {
    // 1. Verificar autenticación.
    if (!request.auth) {
      throw new functions.https.HttpsError(
        "unauthenticated",
        "Debes iniciar sesión para eliminar tu cuenta."
      );
    }
    const uid = request.auth.uid;

    // 2. Verificar reautenticación reciente (<5 minutos).
    // El cliente debe pasar un ID token fresco para confirmar identidad.
    const authTime = request.auth.token.auth_time;
    const fiveMinutesAgo = Math.floor(Date.now() / 1000) - 5 * 60;
    if (authTime < fiveMinutesAgo) {
      throw new functions.https.HttpsError(
        "failed-precondition",
        "Se requiere reautenticación reciente (menos de 5 minutos)."
      );
    }

    functions.logger.info(`deleteUserAccount: iniciando para uid=${uid}`);

    try {
      // 3. Marcar la cuenta como "eliminación en curso" en Firestore.
      // Esto bloquea nuevas escrituras del cliente (ver reglas).
      const userRef = db.collection("users").doc(uid);
      await userRef.update({
        deletionInProgress: true,
        deletionStartedAt: admin.firestore.FieldValue.serverTimestamp(),
      });

      // 4. Eliminar subcolecciones directas del usuario.
      let totalDeleted = 0;
      for (const col of USER_SUBCOLLECTIONS) {
        const n = await deleteSubcollection(userRef.collection(col));
        totalDeleted += n;
        functions.logger.info(`  deleted ${n} docs from ${col}`);
      }

      // 5. Eliminar completions en grupos ajenos.
      const completionsDeleted = await deleteUserCompletions(uid);
      totalDeleted += completionsDeleted;
      functions.logger.info(`  deleted ${completionsDeleted} completions`);

      // 6. Eliminar membresías.
      const membershipsDeleted = await deleteUserMemberships(uid);
      totalDeleted += membershipsDeleted;
      functions.logger.info(`  deleted ${membershipsDeleted} memberships`);

      // 7. Gestionar grupos del trainer (no se eliminan; se marcan).
      const affectedGroups = await handleTrainerGroups(uid);
      if (affectedGroups.length > 0) {
        functions.logger.warn(
          `  ${affectedGroups.length} grupos de entrenador marcados: ${affectedGroups.join(", ")}`
        );
      }

      // 8. Eliminar invitaciones del trainer.
      const invitesDeleted = await deleteUserGroupInvites(uid);
      totalDeleted += invitesDeleted;
      functions.logger.info(`  deleted ${invitesDeleted} invites`);

      // 9. Eliminar documento raíz del usuario.
      await userRef.delete();
      totalDeleted += 1;

      // 10. Eliminar cuenta de Firebase Auth.
      await auth.deleteUser(uid);

      functions.logger.info(
        `deleteUserAccount: completado uid=${uid}, total_docs=${totalDeleted}`
      );

      return {
        success: true,
        message: `Cuenta eliminada. ${totalDeleted} documentos procesados.`,
      };
    } catch (err) {
      functions.logger.error(`deleteUserAccount: error uid=${uid}`, err);
      throw new functions.https.HttpsError(
        "internal",
        "Error al eliminar la cuenta. Los datos parciales pueden limpiarse en el siguiente intento."
      );
    }
  }
);

// ── Auth trigger: limpieza residual ──────────────────────────────────────

/**
 * Se ejecuta cuando Firebase Auth elimina un usuario (p.ej., desde consola).
 * Intenta limpiar datos residuales que deleteUserAccount pudo no haber
 * terminado (p.ej., si la función fue interrumpida o el usuario fue eliminado
 * manualmente).
 */
export const onUserDeleted = functions.auth.user().onDelete(async (user) => {
  const uid = user.uid;
  functions.logger.info(`onUserDeleted: limpieza residual uid=${uid}`);

  const userRef = db.collection("users").doc(uid);
  const snap = await userRef.get();

  if (!snap.exists) {
    functions.logger.info(`onUserDeleted: sin datos residuales uid=${uid}`);
    return;
  }

  // Limpiar subcolecciones si aún existen.
  for (const col of USER_SUBCOLLECTIONS) {
    const n = await deleteSubcollection(userRef.collection(col));
    if (n > 0) {
      functions.logger.info(
        `onUserDeleted: deleted ${n} residual docs from ${col}`
      );
    }
  }

  await deleteUserCompletions(uid);
  await deleteUserMemberships(uid);
  await userRef.delete().catch(() => {});

  functions.logger.info(`onUserDeleted: limpieza completada uid=${uid}`);
});
