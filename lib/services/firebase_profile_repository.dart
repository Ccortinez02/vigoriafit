import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../models/profile.dart';
import 'auth_service.dart';
import 'profile_repository.dart';

/// Core Firestore API, default database; private fields never go in users/{uid}.
class FirebaseProfileRepository implements ProfileRepository {
  FirebaseFirestore get _db => FirebaseFirestore.instance;
  static const _basicFields = [
    'name',
    'goal',
    'level',
    'daysPerWeek',
    'hasGym',
  ];
  static const _privateFields = [
    'age',
    'heightCm',
    'weightKg',
    'targetWeightKg',
    'conditions',
    'allergies',
  ];
  Map<String, dynamic> _basic(Profile profile) => Map.fromEntries(
    profile.toMap().entries.where((entry) => _basicFields.contains(entry.key)),
  );
  Map<String, dynamic> _private(Profile profile) => Map.fromEntries(
    profile.toMap().entries.where((entry) => _privateFields.contains(entry.key)),
  );

  @override
  Future<AccountProfile> loadOrCreate(AccountIdentity user) async {
    final ref = _db.collection('users').doc(user.uid);
    final health = ref.collection('private').doc('health_profile');
    // Verificar sesión y refrescar token ANTES de los reads de Firestore.
    // En Android release con FAD, el SDK de App Check puede dejar requests
    // en cola esperando un token inválido. Forzar el refresco del Auth token
    // asegura que Firestore reciba credenciales válidas desde el primer request.
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser?.uid != user.uid) throw StateError('La sesión cambió.');
    await currentUser!.getIdToken();
    final values = await Future.wait([
      ref.get(const GetOptions(source: Source.server)),
      health.get(const GetOptions(source: Source.server)),
    ]).timeout(const Duration(seconds: 20));
    // Usar .exists en lugar de data()!=null: el SDK iOS puede retornar data()={}
    // (mapa vacío, no null) para documentos inexistentes contra el emulador,
    // lo que haría que la condición siguiente sea false y se salte la transacción.
    var base = values[0].exists ? values[0].data() : null;
    var private = values[1].exists ? values[1].data() : null;
    if (base == null || private == null) {
      await _db
          .runTransaction((tx) async {
            final a = await tx.get(ref);
            final b = await tx.get(health);
            final initial = Profile(name: user.name);
            if (!a.exists) {
              tx.set(ref, {
                ..._basic(initial),
                'onboarded': false,
                'createdAt': FieldValue.serverTimestamp(),
                'updatedAt': FieldValue.serverTimestamp(),
              });
            }
            if (!b.exists) {
              tx.set(health, {
                ..._private(initial),
                'updatedAt': FieldValue.serverTimestamp(),
              });
            }
            // SDK iOS emulador puede retornar exists=true con data()={} dentro de la
            // transacción para docs inexistentes; verificar también isNotEmpty.
            final aData = a.exists ? a.data() : null;
            final bData = b.exists ? b.data() : null;
            base = (aData != null && aData.isNotEmpty ? aData : null) ?? {..._basic(initial), 'onboarded': false};
            private = (bData != null && bData.isNotEmpty ? bData : null) ?? _private(initial);
          })
          .timeout(const Duration(seconds: 20));
    }
    // currentUser y token ya verificados al inicio; sólo leer claims.
    final token = await currentUser.getIdTokenResult();
    // H16: Role is determined solely by the Firebase Auth custom claim 'trainer'.
    // Email-based role check removed: it granted UI access without server authorization.
    final isTrainer = token.claims?['trainer'] == true;
    final merged = {...base!, ...private!};
    return AccountProfile(
      Profile.fromMap(merged),
      onboarded: base!['onboarded'] == true,
      trainer: isTrainer,
    );
  }

  @override
  Future<void> save(
    String uid,
    Profile profile, {
    required bool onboarded,
  }) async {
    final ref = _db.collection('users').doc(uid);
    // A transaction fails offline instead of silently queuing a profile overwrite.
    await _db
        .runTransaction((tx) async {
          final current = await tx.get(ref);
          if (!current.exists) throw StateError('Primero recupera el perfil.');
          tx.update(ref, {
            ..._basic(profile),
            'onboarded': onboarded,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          tx.set(ref.collection('private').doc('health_profile'), {
            ..._private(profile),
            'updatedAt': FieldValue.serverTimestamp(),
          });
        })
        .timeout(const Duration(seconds: 20));
  }
}
