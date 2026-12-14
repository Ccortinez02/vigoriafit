import '../models/profile.dart';
import '../models/workout.dart';
import '../models/workout_session.dart';

/// Grupo muscular principal que trabaja un ejercicio.
enum MuscleGroup {
  pecho,
  espalda,
  hombros,
  biceps,
  triceps,
  cuadriceps,
  femorales,
  gluteos,
  gemelos,
  core,
  cardio,
  movilidad,
}

extension MuscleGroupX on MuscleGroup {
  String get label => switch (this) {
        MuscleGroup.pecho => 'Pecho',
        MuscleGroup.espalda => 'Espalda',
        MuscleGroup.hombros => 'Hombros',
        MuscleGroup.biceps => 'Bíceps',
        MuscleGroup.triceps => 'Tríceps',
        MuscleGroup.cuadriceps => 'Cuádriceps',
        MuscleGroup.femorales => 'Femorales',
        MuscleGroup.gluteos => 'Glúteos',
        MuscleGroup.gemelos => 'Gemelos',
        MuscleGroup.core => 'Core / abdomen',
        MuscleGroup.cardio => 'Cardio',
        MuscleGroup.movilidad => 'Movilidad',
      };

  /// Grupos grandes: reciben más ejercicios al generar una rutina.
  bool get isLarge => switch (this) {
        MuscleGroup.pecho ||
        MuscleGroup.espalda ||
        MuscleGroup.cuadriceps ||
        MuscleGroup.femorales ||
        MuscleGroup.gluteos =>
          true,
        _ => false,
      };
}

/// Implemento que requiere el ejercicio.
enum Equipment { bodyweight, dumbbell, barbell, machine, cable, bars, accessory }

extension EquipmentX on Equipment {
  String get label => switch (this) {
        Equipment.bodyweight => 'Sin equipo',
        Equipment.dumbbell => 'Mancuernas',
        Equipment.barbell => 'Barra',
        Equipment.machine => 'Máquina',
        Equipment.cable => 'Polea',
        Equipment.bars => 'Barra fija / paralelas',
        Equipment.accessory => 'Accesorio',
      };
}

/// Qué equipamiento tiene disponible el usuario para entrenar.
enum EquipmentAccess { home, homeEquipped, gym }

extension EquipmentAccessX on EquipmentAccess {
  String get label => switch (this) {
        EquipmentAccess.home => 'Casa sin equipo',
        EquipmentAccess.homeEquipped => 'Casa con mancuernas',
        EquipmentAccess.gym => 'Gimnasio',
      };

  bool allows(Equipment e) => switch (this) {
        EquipmentAccess.home => e == Equipment.bodyweight,
        EquipmentAccess.homeEquipped => e == Equipment.bodyweight ||
            e == Equipment.dumbbell ||
            e == Equipment.accessory,
        EquipmentAccess.gym => true,
      };

  static EquipmentAccess forProfile(Profile p) =>
      p.hasGym ? EquipmentAccess.gym : EquipmentAccess.home;
}

/// Definición de un ejercicio de la biblioteca.
class ExerciseDef {
  final String id;
  final String name;
  final MuscleGroup primary;
  final List<MuscleGroup> secondary;
  final Equipment equipment;
  final Level level;
  final TrackingType tracking;
  final String defaultSets;
  final int restSeconds;
  final bool compound;
  final String description;

  /// Clave de las fotos en `assets/exercises/photos/{photo}_0.jpg` y `_1.jpg`.
  final String? photo;

  /// Ilustración antigua en `assets/exercises/{png}.png` (si no hay foto).
  final String? png;
  final List<HealthCondition> avoid;

  /// Palabras extra para la búsqueda (sinónimos, nombre en inglés).
  final List<String> aliases;

  const ExerciseDef({
    required this.id,
    required this.name,
    required this.primary,
    this.secondary = const [],
    required this.equipment,
    this.level = Level.beginner,
    this.tracking = TrackingType.repsAndLoad,
    required this.defaultSets,
    this.restSeconds = 60,
    this.compound = false,
    required this.description,
    this.photo,
    this.png,
    this.avoid = const [],
    this.aliases = const [],
  });

  bool get needsGym =>
      equipment == Equipment.barbell ||
      equipment == Equipment.machine ||
      equipment == Equipment.cable ||
      equipment == Equipment.bars;

  List<MuscleGroup> get muscles => [primary, ...secondary];

  /// Convierte la definición en un ejercicio de rutina. El `pose` guarda el id
  /// de la biblioteca para poder resolver fotos y alternativas después.
  Exercise toExercise({String? sets, int? rest, TrackingType? tracking, String note = ''}) =>
      Exercise(
        name,
        sets ?? defaultSets,
        note,
        id,
        avoid,
        rest ?? restSeconds,
        tracking ?? this.tracking,
        description,
      );
}

/// Imágenes resueltas para un ejercicio.
class ExerciseMedia {
  /// Fotos (inicio y fin del movimiento). Vacío si no hay fotos.
  final List<String> frames;

  /// Ilustración estática, usada si no hay fotos.
  final String? still;
  const ExerciseMedia({this.frames = const [], this.still});
  bool get hasPhotos => frames.isNotEmpty;
}

/// Biblioteca de ejercicios con fotos reales (free-exercise-db, dominio
/// público) y descripciones en español.
class ExerciseLibrary {
  ExerciseLibrary._();

  static const _rr = TrackingType.reps;
  static const _dur = TrackingType.duration;
  static const _knee = [HealthCondition.lesionRodilla];
  static const _back = [HealthCondition.lesionEspalda];

  static const List<ExerciseDef> all = [
    // ── Pecho ────────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'bench_press', name: 'Press banca', photo: 'bench_press',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.triceps, MuscleGroup.hombros],
      equipment: Equipment.barbell, compound: true,
      defaultSets: '4 x 8-10', restSeconds: 90,
      aliases: ['bench press', 'press plano', 'barra'],
      description: 'Acostado en el banco, agarra la barra un poco más ancho que '
          'los hombros. Bájala controlado hasta el pecho y empuja hacia arriba '
          'sin despegar los glúteos ni los pies.',
    ),
    ExerciseDef(
      id: 'incline_bench_press', name: 'Press inclinado con barra',
      photo: 'incline_bench_press',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.hombros, MuscleGroup.triceps],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 8-10', restSeconds: 90,
      aliases: ['incline', 'pecho superior'],
      description: 'Banco a 30-45°. Baja la barra hacia la parte alta del pecho '
          'con los codos a unos 45° del torso y empuja hasta extender los brazos.',
    ),
    ExerciseDef(
      id: 'db_bench_press', name: 'Press banca con mancuernas',
      photo: 'db_bench_press',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.triceps, MuscleGroup.hombros],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10', restSeconds: 90,
      aliases: ['dumbbell press'],
      description: 'Acostado con una mancuerna en cada mano a la altura del '
          'pecho. Empuja hacia arriba juntándolas levemente y baja controlado '
          'hasta sentir estiramiento en el pecho.',
    ),
    ExerciseDef(
      id: 'incline_db_press', name: 'Press inclinado con mancuernas',
      photo: 'incline_db_press',
      primary: MuscleGroup.pecho, secondary: [MuscleGroup.hombros],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10', restSeconds: 90,
      aliases: ['pecho superior'],
      description: 'Banco inclinado a 30-45°. Empuja las mancuernas desde los '
          'hombros hacia arriba y bájalas lento, sin rebotar abajo.',
    ),
    ExerciseDef(
      id: 'db_fly', name: 'Aperturas con mancuernas', photo: 'db_fly',
      primary: MuscleGroup.pecho, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['flyes', 'aperturas'],
      description: 'Acostado, brazos arriba con codos levemente flexionados. '
          'Abre los brazos en arco hasta sentir el pecho estirado y vuelve '
          'apretando el pecho, como si abrazaras un árbol.',
    ),
    ExerciseDef(
      id: 'pec_deck', name: 'Pec deck (mariposa)', photo: 'pec_deck',
      primary: MuscleGroup.pecho, equipment: Equipment.machine,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['butterfly', 'contractor', 'peck deck'],
      description: 'Sentado en la máquina con la espalda apoyada. Junta los '
          'brazos al frente apretando el pecho y regresa lento sin que las '
          'placas choquen.',
    ),
    ExerciseDef(
      id: 'machine_chest_press', name: 'Press de pecho en máquina',
      photo: 'machine_chest_press',
      primary: MuscleGroup.pecho, secondary: [MuscleGroup.triceps],
      equipment: Equipment.machine, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      description: 'Ajusta el asiento para que los agarres queden a la altura '
          'del pecho. Empuja hasta casi extender los brazos y vuelve controlado.',
    ),
    ExerciseDef(
      id: 'cable_fly', name: 'Aperturas en polea', photo: 'cable_fly',
      primary: MuscleGroup.pecho, equipment: Equipment.cable,
      level: Level.intermediate, defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['cruce de poleas', 'crossover'],
      description: 'Con las poleas a los lados, lleva los brazos al frente en '
          'arco manteniendo los codos levemente flexionados. Aprieta el pecho '
          'un segundo y regresa lento.',
    ),
    ExerciseDef(
      id: 'pushup', name: 'Flexiones', photo: 'pushup',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.triceps, MuscleGroup.hombros, MuscleGroup.core],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 10-15', restSeconds: 60,
      aliases: ['push up', 'lagartijas', 'planchas'],
      description: 'Manos al ancho de hombros y cuerpo en línea recta. Baja el '
          'pecho casi hasta el suelo y empuja hacia arriba. Si cuesta, apoya '
          'las rodillas.',
    ),
    ExerciseDef(
      id: 'incline_pushup', name: 'Flexiones inclinadas',
      photo: 'incline_pushup',
      primary: MuscleGroup.pecho, secondary: [MuscleGroup.triceps],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['push up inclinado', 'manos elevadas'],
      description: 'Manos sobre un banco, silla firme o mesón. Cuerpo recto, '
          'baja el pecho hacia el apoyo y empuja. Más fácil que la flexión '
          'normal: ideal para empezar.',
    ),
    ExerciseDef(
      id: 'decline_pushup', name: 'Flexiones con pies elevados',
      photo: 'decline_pushup',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.hombros, MuscleGroup.triceps],
      equipment: Equipment.bodyweight, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 10', restSeconds: 60,
      aliases: ['decline push up', 'pecho superior'],
      description: 'Pies sobre una silla o banco y manos en el suelo. Baja '
          'controlado manteniendo el core firme. Trabaja más la parte alta '
          'del pecho y los hombros.',
    ),
    ExerciseDef(
      id: 'pushup_side_plank', name: 'Flexión con plancha lateral',
      photo: 'pushup_side_plank',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.hombros, MuscleGroup.core],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 8 c/lado', restSeconds: 60,
      description: 'Haz una flexión y al subir gira el cuerpo hacia un lado '
          'elevando un brazo al techo. Vuelve y repite hacia el otro lado.',
    ),
    ExerciseDef(
      id: 'chest_dip', name: 'Fondos en paralelas', photo: 'chest_dip',
      primary: MuscleGroup.pecho,
      secondary: [MuscleGroup.triceps, MuscleGroup.hombros],
      equipment: Equipment.bars, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 8-12', restSeconds: 90,
      aliases: ['dips', 'fondos'],
      description: 'En las paralelas, inclina el torso un poco hacia adelante. '
          'Baja hasta que los codos formen 90° y empuja hacia arriba sin '
          'encoger los hombros.',
    ),

    // ── Espalda ──────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'barbell_row', name: 'Remo con barra', photo: 'barbell_row',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '4 x 8-10', restSeconds: 90, avoid: _back,
      aliases: ['barbell row', 'remo inclinado'],
      description: 'Inclinado unos 45° con la espalda recta. Lleva la barra '
          'hacia el abdomen juntando los omóplatos y baja controlado.',
    ),
    ExerciseDef(
      id: 'db_row', name: 'Remo con mancuerna', photo: 'db_row',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10 c/lado', restSeconds: 75,
      aliases: ['remo a una mano', 'dumbbell row'],
      description: 'Apoya rodilla y mano en un banco. Con la otra mano, lleva '
          'la mancuerna hacia la cadera con el codo pegado al cuerpo y baja '
          'estirando la espalda.',
    ),
    ExerciseDef(
      id: 'lat_pulldown', name: 'Jalón al pecho', photo: 'lat_pulldown',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.cable, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      aliases: ['lat pulldown', 'polea alta', 'dorsales'],
      description: 'Sentado, agarra la barra ancha. Jala hacia la parte alta '
          'del pecho llevando los codos hacia abajo y atrás. Sube lento '
          'estirando los dorsales.',
    ),
    ExerciseDef(
      id: 'close_pulldown', name: 'Jalón agarre cerrado',
      photo: 'close_pulldown',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.cable, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      description: 'Igual que el jalón al pecho, pero con agarre estrecho. '
          'Mantén el pecho alto y lleva la barra hasta el esternón.',
    ),
    ExerciseDef(
      id: 'seated_cable_row', name: 'Remo sentado en polea',
      photo: 'seated_cable_row',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.cable, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      aliases: ['remo bajo', 'cable row'],
      description: 'Sentado con las piernas semiflexionadas y la espalda recta. '
          'Jala el agarre hacia el abdomen apretando los omóplatos y extiende '
          'los brazos sin encorvarte.',
    ),
    ExerciseDef(
      id: 'pullup', name: 'Dominadas', photo: 'pullup',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.bars, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 6-10', restSeconds: 90,
      aliases: ['pull up', 'barra fija'],
      description: 'Cuélgate de la barra con agarre prono algo más ancho que '
          'los hombros. Sube hasta pasar la barbilla sobre la barra y baja '
          'completo y controlado.',
    ),
    ExerciseDef(
      id: 'chinup', name: 'Dominadas supinas', photo: 'chinup',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.bars, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 6-10', restSeconds: 90,
      aliases: ['chin up'],
      description: 'Agarre con palmas hacia ti, al ancho de hombros. Sube '
          'llevando el pecho a la barra; trabaja más los bíceps que la '
          'dominada normal.',
    ),
    ExerciseDef(
      id: 'inverted_row', name: 'Remo invertido', photo: 'inverted_row',
      primary: MuscleGroup.espalda,
      secondary: [MuscleGroup.biceps, MuscleGroup.core],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 8-12', restSeconds: 60,
      aliases: ['australian pull up', 'remo bajo mesa'],
      description: 'Bajo una barra baja o una mesa muy firme, cuerpo recto. '
          'Jala el pecho hacia la barra apretando la espalda y baja lento.',
    ),
    ExerciseDef(
      id: 'machine_row', name: 'Remo máquina', photo: 'machine_row',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.biceps],
      equipment: Equipment.machine, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      description: 'Pecho apoyado en el respaldo. Jala los agarres hacia atrás '
          'juntando los omóplatos y extiende los brazos controlado.',
    ),
    ExerciseDef(
      id: 'back_extension', name: 'Hiperextensiones',
      photo: 'back_extension',
      primary: MuscleGroup.espalda,
      secondary: [MuscleGroup.gluteos, MuscleGroup.femorales],
      equipment: Equipment.machine, tracking: _rr,
      defaultSets: '3 x 12-15', restSeconds: 60,
      aliases: ['lumbares', 'back extension'],
      description: 'En el banco de hiperextensiones, baja el torso con la '
          'espalda recta y sube hasta alinear el cuerpo. No hiperextiendas '
          'la zona lumbar arriba.',
    ),
    ExerciseDef(
      id: 'superman', name: 'Superman', photo: 'superman',
      primary: MuscleGroup.espalda, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.bodyweight, tracking: _rr,
      defaultSets: '3 x 12', restSeconds: 45,
      aliases: ['lumbares'],
      description: 'Boca abajo con brazos estirados al frente. Eleva a la vez '
          'brazos, pecho y piernas unos centímetros, mantén 2 segundos y baja.',
    ),
    ExerciseDef(
      id: 'deadlift', name: 'Peso muerto', photo: 'deadlift',
      primary: MuscleGroup.espalda,
      secondary: [MuscleGroup.femorales, MuscleGroup.gluteos],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 5-8', restSeconds: 120, avoid: _back,
      aliases: ['deadlift'],
      description: 'Barra sobre la mitad del pie. Con la espalda neutra, empuja '
          'el suelo con las piernas y extiende la cadera hasta quedar de pie. '
          'Baja la barra pegada a las piernas.',
    ),
    ExerciseDef(
      id: 'straight_arm_pulldown', name: 'Pullover en polea',
      photo: 'straight_arm_pulldown',
      primary: MuscleGroup.espalda, equipment: Equipment.cable,
      level: Level.intermediate, defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['brazos rectos', 'straight arm'],
      description: 'De pie frente a la polea alta, brazos casi rectos. Lleva la '
          'cuerda hacia los muslos activando los dorsales y vuelve lento.',
    ),

    // ── Hombros ──────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'military_press', name: 'Press militar', photo: 'military_press',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.triceps],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 8-10', restSeconds: 90,
      aliases: ['overhead press', 'press de hombros'],
      description: 'De pie, barra a la altura de la clavícula. Empuja sobre la '
          'cabeza hasta extender los brazos, con glúteos y abdomen apretados.',
    ),
    ExerciseDef(
      id: 'db_shoulder_press', name: 'Press hombro mancuernas',
      photo: 'db_shoulder_press',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.triceps],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10', restSeconds: 75,
      aliases: ['press de hombros', 'shoulder press'],
      description: 'Sentado o de pie, mancuernas a la altura de los hombros. '
          'Empuja hacia arriba hasta casi extender los brazos y baja controlado.',
    ),
    ExerciseDef(
      id: 'arnold_press', name: 'Press Arnold', photo: 'arnold_press',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.triceps],
      equipment: Equipment.dumbbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 10', restSeconds: 75,
      description: 'Empieza con las palmas hacia ti frente al pecho. Al empujar '
          'hacia arriba gira las muñecas hasta que miren al frente.',
    ),
    ExerciseDef(
      id: 'lateral_raise', name: 'Elevaciones laterales',
      photo: 'lateral_raise',
      primary: MuscleGroup.hombros, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12-15', restSeconds: 45,
      aliases: ['vuelos laterales', 'lateral raise'],
      description: 'De pie, mancuernas a los lados. Eleva los brazos hacia los '
          'lados hasta la altura de los hombros con codos levemente '
          'flexionados. Baja lento.',
    ),
    ExerciseDef(
      id: 'front_raise', name: 'Elevaciones frontales', photo: 'front_raise',
      primary: MuscleGroup.hombros, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12', restSeconds: 45,
      aliases: ['vuelos frontales'],
      description: 'Eleva las mancuernas al frente hasta la altura de los ojos '
          'sin balancear el cuerpo y baja controlado.',
    ),
    ExerciseDef(
      id: 'reverse_fly', name: 'Pájaros (deltoide posterior)',
      photo: 'reverse_fly',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.espalda],
      equipment: Equipment.dumbbell, defaultSets: '3 x 12-15', restSeconds: 45,
      aliases: ['reverse fly', 'posterior'],
      description: 'Inclinado hacia adelante con la espalda recta. Abre los '
          'brazos hacia los lados juntando los omóplatos y baja lento.',
    ),
    ExerciseDef(
      id: 'machine_shoulder_press', name: 'Press de hombros en máquina',
      photo: 'machine_shoulder_press',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.triceps],
      equipment: Equipment.machine, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75,
      description: 'Ajusta el asiento para que los agarres queden a la altura '
          'de los hombros. Empuja hacia arriba y baja sin soltar la tensión.',
    ),
    ExerciseDef(
      id: 'face_pull', name: 'Face pull', photo: 'face_pull',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.espalda],
      equipment: Equipment.cable, defaultSets: '3 x 12-15', restSeconds: 60,
      aliases: ['jalón a la cara'],
      description: 'Polea alta con cuerda. Jala hacia la cara separando las '
          'manos y llevando los codos altos. Excelente para la postura.',
    ),
    ExerciseDef(
      id: 'db_shrug', name: 'Encogimientos con mancuernas', photo: 'db_shrug',
      primary: MuscleGroup.hombros, equipment: Equipment.dumbbell,
      defaultSets: '3 x 15', restSeconds: 45,
      aliases: ['trapecio', 'shrug'],
      description: 'De pie con una mancuerna en cada mano. Sube los hombros '
          'hacia las orejas, mantén un segundo y baja sin girarlos.',
    ),
    ExerciseDef(
      id: 'upright_row', name: 'Remo al mentón', photo: 'upright_row',
      primary: MuscleGroup.hombros, equipment: Equipment.barbell,
      level: Level.intermediate, defaultSets: '3 x 10-12', restSeconds: 60,
      aliases: ['upright row'],
      description: 'Barra frente a los muslos. Súbela pegada al cuerpo hasta '
          'el pecho con los codos por encima de las manos. Baja lento.',
    ),
    ExerciseDef(
      id: 'arm_circles', name: 'Círculos de brazos', photo: 'arm_circles',
      primary: MuscleGroup.hombros, secondary: [MuscleGroup.movilidad],
      equipment: Equipment.bodyweight, tracking: _dur,
      defaultSets: '2 x 30 seg', restSeconds: 20,
      aliases: ['calentamiento hombros'],
      description: 'Brazos estirados a los lados. Haz círculos pequeños que se '
          'van agrandando; cambia de sentido a la mitad.',
    ),

    // ── Bíceps ───────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'barbell_curl', name: 'Curl con barra', photo: 'barbell_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.barbell,
      defaultSets: '3 x 10-12', restSeconds: 60,
      aliases: ['curl biceps'],
      description: 'De pie, barra con agarre supino. Flexiona los codos sin '
          'moverlos del costado y baja lento hasta estirar los brazos.',
    ),
    ExerciseDef(
      id: 'db_curl', name: 'Curl bíceps', photo: 'db_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['curl con mancuernas', 'bicep curl'],
      description: 'Mancuernas a los lados con palmas al frente. Sube el peso '
          'hacia los hombros sin balancear el torso y baja lentamente.',
    ),
    ExerciseDef(
      id: 'hammer_curl', name: 'Curl martillo', photo: 'hammer_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['hammer'],
      description: 'Como el curl, pero con las palmas mirándose entre sí. '
          'Trabaja también el antebrazo.',
    ),
    ExerciseDef(
      id: 'preacher_curl', name: 'Curl predicador', photo: 'preacher_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.barbell,
      defaultSets: '3 x 10-12', restSeconds: 60,
      aliases: ['banco scott'],
      description: 'Brazos apoyados en el banco predicador. Sube la barra '
          'contrayendo el bíceps y baja hasta casi extender, sin bloquear.',
    ),
    ExerciseDef(
      id: 'concentration_curl', name: 'Curl concentrado',
      photo: 'concentration_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12 c/brazo', restSeconds: 45,
      description: 'Sentado, codo apoyado en la cara interna del muslo. Sube la '
          'mancuerna lento apretando el bíceps arriba.',
    ),
    ExerciseDef(
      id: 'cable_curl', name: 'Curl en polea', photo: 'cable_curl',
      primary: MuscleGroup.biceps, equipment: Equipment.cable,
      defaultSets: '3 x 12', restSeconds: 60,
      description: 'Frente a la polea baja con barra. Flexiona los codos '
          'manteniéndolos fijos al costado; la polea mantiene tensión constante.',
    ),

    // ── Tríceps ──────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'triceps_pushdown', name: 'Extensión tríceps polea',
      photo: 'triceps_pushdown',
      primary: MuscleGroup.triceps, equipment: Equipment.cable,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['pushdown', 'jalón tríceps'],
      description: 'Frente a la polea alta, codos pegados al cuerpo. Extiende '
          'los brazos hacia abajo y regresa controlado sin mover los codos.',
    ),
    ExerciseDef(
      id: 'rope_pushdown', name: 'Extensión de tríceps con cuerda',
      photo: 'rope_pushdown',
      primary: MuscleGroup.triceps, equipment: Equipment.cable,
      defaultSets: '3 x 12', restSeconds: 60,
      description: 'Igual que la extensión en polea, pero con cuerda: al final '
          'separa las manos para contraer más el tríceps.',
    ),
    ExerciseDef(
      id: 'skullcrusher', name: 'Press francés', photo: 'skullcrusher',
      primary: MuscleGroup.triceps, equipment: Equipment.barbell,
      level: Level.intermediate, defaultSets: '3 x 10', restSeconds: 75,
      aliases: ['skull crusher', 'rompecráneos'],
      description: 'Acostado, barra EZ sobre el pecho con brazos extendidos. '
          'Flexiona solo los codos llevando la barra hacia la frente y extiende.',
    ),
    ExerciseDef(
      id: 'bench_dip', name: 'Fondos en banco', photo: 'bench_dip',
      primary: MuscleGroup.triceps, secondary: [MuscleGroup.hombros],
      equipment: Equipment.bodyweight, tracking: _rr,
      defaultSets: '3 x 10-12', restSeconds: 60,
      aliases: ['fondos en silla', 'dips'],
      description: 'Manos en el borde de un banco o silla firme detrás de ti. '
          'Baja doblando los codos hasta 90° y empuja hacia arriba.',
    ),
    ExerciseDef(
      id: 'overhead_db_extension', name: 'Extensión de tríceps sobre la cabeza',
      photo: 'overhead_db_extension',
      primary: MuscleGroup.triceps, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['copa', 'overhead'],
      description: 'Sostén una mancuerna con ambas manos sobre la cabeza. Baja '
          'detrás de la nuca doblando los codos y extiende de nuevo.',
    ),
    ExerciseDef(
      id: 'triceps_kickback', name: 'Patada de tríceps',
      photo: 'triceps_kickback',
      primary: MuscleGroup.triceps, equipment: Equipment.dumbbell,
      defaultSets: '3 x 12 c/brazo', restSeconds: 45,
      aliases: ['kickback'],
      description: 'Inclinado, codo pegado al costado a 90°. Extiende el brazo '
          'hacia atrás hasta dejarlo recto y vuelve lento.',
    ),
    ExerciseDef(
      id: 'diamond_pushup', name: 'Flexiones cerradas',
      photo: 'diamond_pushup',
      primary: MuscleGroup.triceps, secondary: [MuscleGroup.pecho],
      equipment: Equipment.bodyweight, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 8-12', restSeconds: 60,
      aliases: ['diamante', 'close push up'],
      description: 'Flexión con las manos juntas bajo el pecho. Mantén los '
          'codos pegados al cuerpo al bajar.',
    ),

    // ── Cuádriceps ───────────────────────────────────────────────────────
    ExerciseDef(
      id: 'barbell_squat', name: 'Sentadilla con barra',
      photo: 'barbell_squat',
      primary: MuscleGroup.cuadriceps,
      secondary: [MuscleGroup.gluteos, MuscleGroup.femorales, MuscleGroup.core],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '4 x 8-10', restSeconds: 120,
      aliases: ['squat', 'sentadilla'],
      description: 'Barra sobre los trapecios, pies al ancho de hombros. Baja '
          'con el pecho erguido hasta que los muslos queden paralelos al suelo '
          'y sube empujando desde los talones.',
    ),
    ExerciseDef(
      id: 'squat', name: 'Sentadillas', photo: 'squat',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 15', restSeconds: 60,
      aliases: ['squat', 'sentadilla libre'],
      description: 'De pie, pies al ancho de hombros. Baja como si te sentaras '
          'hasta 90° o más, con el pecho erguido y las rodillas alineadas con '
          'los pies.',
    ),
    ExerciseDef(
      id: 'goblet_squat', name: 'Sentadilla goblet', photo: 'goblet_squat',
      primary: MuscleGroup.cuadriceps,
      secondary: [MuscleGroup.gluteos, MuscleGroup.core],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 12', restSeconds: 75,
      aliases: ['kettlebell'],
      description: 'Sostén una mancuerna o pesa rusa frente al pecho. Baja en '
          'sentadilla profunda manteniendo el torso erguido y los codos entre '
          'las rodillas.',
    ),
    ExerciseDef(
      id: 'leg_press', name: 'Prensa', photo: 'leg_press',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.machine, compound: true,
      defaultSets: '4 x 10-12', restSeconds: 90,
      aliases: ['leg press', 'prensa de piernas'],
      description: 'Pies al ancho de hombros en la plataforma. Baja hasta que '
          'las rodillas formen 90° y empuja sin bloquearlas arriba.',
    ),
    ExerciseDef(
      id: 'leg_extension', name: 'Extensión de cuádriceps',
      photo: 'leg_extension',
      primary: MuscleGroup.cuadriceps, equipment: Equipment.machine,
      defaultSets: '3 x 12-15', restSeconds: 60,
      aliases: ['leg extension', 'sillón de cuádriceps'],
      description: 'Sentado en la máquina, extiende las piernas, mantén un '
          'segundo arriba y baja controlado.',
    ),
    ExerciseDef(
      id: 'lunge', name: 'Zancadas', photo: 'lunge',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 12 c/pierna', restSeconds: 60,
      aliases: ['lunge', 'estocadas', 'desplantes'],
      description: 'Da un paso largo y baja hasta que ambas rodillas formen 90°. '
          'La rodilla de atrás casi toca el suelo. Empuja y alterna piernas.',
    ),
    ExerciseDef(
      id: 'db_lunge', name: 'Zancadas con mancuernas', photo: 'db_lunge',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10 c/pierna', restSeconds: 75,
      aliases: ['estocadas', 'desplantes'],
      description: 'Una mancuerna en cada mano. Da un paso al frente, baja '
          'hasta 90° con el torso erguido y vuelve empujando con el talón.',
    ),
    ExerciseDef(
      id: 'split_squat', name: 'Sentadilla búlgara', photo: 'split_squat',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.dumbbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 10 c/pierna', restSeconds: 75,
      aliases: ['split squat', 'bulgara'],
      description: 'Una pierna adelante y la otra atrás (en el suelo o sobre un '
          'banco). Baja recto hasta que la rodilla de atrás casi toque el suelo.',
    ),
    ExerciseDef(
      id: 'hack_squat', name: 'Sentadilla hack', photo: 'hack_squat',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.machine, level: Level.intermediate, compound: true,
      defaultSets: '3 x 10', restSeconds: 90,
      description: 'Espalda apoyada en la máquina hack. Baja hasta 90° de '
          'rodilla y empuja con toda la planta del pie.',
    ),
    ExerciseDef(
      id: 'jump_squat', name: 'Sentadilla con salto', photo: 'jump_squat',
      primary: MuscleGroup.cuadriceps,
      secondary: [MuscleGroup.gluteos, MuscleGroup.cardio],
      equipment: Equipment.bodyweight, tracking: _rr,
      level: Level.intermediate, compound: true,
      defaultSets: '3 x 12', restSeconds: 45, avoid: _knee,
      aliases: ['jump squat', 'pliometria'],
      description: 'Haz una sentadilla y al subir salta con fuerza. Aterriza '
          'suave con las rodillas flexionadas y encadena la siguiente.',
    ),
    ExerciseDef(
      id: 'step_up', name: 'Subidas al cajón', photo: 'step_up',
      primary: MuscleGroup.cuadriceps, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10 c/pierna', restSeconds: 60,
      aliases: ['step up', 'escalón'],
      description: 'Sube a un cajón o escalón firme apoyando todo el pie y '
          'empujando con esa pierna. Baja controlado y alterna.',
    ),

    // ── Femorales ────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'romanian_deadlift', name: 'Peso muerto rumano',
      photo: 'romanian_deadlift',
      primary: MuscleGroup.femorales,
      secondary: [MuscleGroup.gluteos, MuscleGroup.espalda],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '3 x 10', restSeconds: 90, avoid: _back,
      aliases: ['rdl', 'rumano'],
      description: 'De pie con la barra frente a los muslos. Lleva la cadera '
          'atrás deslizando la barra por las piernas con la espalda recta '
          'hasta sentir estiramiento atrás del muslo, y sube.',
    ),
    ExerciseDef(
      id: 'db_rdl', name: 'Peso muerto rumano con mancuernas', photo: 'db_rdl',
      primary: MuscleGroup.femorales, secondary: [MuscleGroup.gluteos],
      equipment: Equipment.dumbbell, compound: true,
      defaultSets: '3 x 10-12', restSeconds: 75, avoid: _back,
      aliases: ['rdl', 'piernas rígidas'],
      description: 'Igual que el rumano con barra, con una mancuerna en cada '
          'mano. Rodillas levemente flexionadas y espalda neutra.',
    ),
    ExerciseDef(
      id: 'lying_leg_curl', name: 'Curl femoral', photo: 'lying_leg_curl',
      primary: MuscleGroup.femorales, equipment: Equipment.machine,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['leg curl', 'isquiotibiales'],
      description: 'Boca abajo en la máquina. Flexiona las rodillas llevando '
          'los talones hacia los glúteos y baja controlado sin rebotar.',
    ),
    ExerciseDef(
      id: 'seated_leg_curl', name: 'Curl femoral sentado',
      photo: 'seated_leg_curl',
      primary: MuscleGroup.femorales, equipment: Equipment.machine,
      defaultSets: '3 x 12', restSeconds: 60,
      aliases: ['leg curl', 'isquiotibiales'],
      description: 'Sentado con el rodillo sobre los tobillos. Flexiona las '
          'rodillas hacia abajo y regresa lento.',
    ),

    // ── Glúteos ──────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'hip_thrust', name: 'Hip thrust', photo: 'hip_thrust',
      primary: MuscleGroup.gluteos, secondary: [MuscleGroup.femorales],
      equipment: Equipment.barbell, level: Level.intermediate, compound: true,
      defaultSets: '4 x 10', restSeconds: 90,
      aliases: ['empuje de cadera', 'puente con barra'],
      description: 'Espalda alta apoyada en un banco y barra sobre la cadera. '
          'Eleva la cadera apretando los glúteos hasta alinear el torso con '
          'los muslos.',
    ),
    ExerciseDef(
      id: 'glute_bridge', name: 'Puente de glúteo', photo: 'glute_bridge',
      primary: MuscleGroup.gluteos,
      secondary: [MuscleGroup.femorales, MuscleGroup.core],
      equipment: Equipment.bodyweight, tracking: _rr, compound: true,
      defaultSets: '3 x 15', restSeconds: 45,
      aliases: ['bridge', 'puente'],
      description: 'Boca arriba, rodillas dobladas y pies apoyados. Eleva la '
          'cadera apretando los glúteos hasta alinear hombros, cadera y '
          'rodillas. Baja lento.',
    ),
    ExerciseDef(
      id: 'single_leg_bridge', name: 'Puente de glúteo a una pierna',
      photo: 'single_leg_bridge',
      primary: MuscleGroup.gluteos, secondary: [MuscleGroup.femorales],
      equipment: Equipment.bodyweight, tracking: _rr,
      level: Level.intermediate,
      defaultSets: '3 x 10 c/pierna', restSeconds: 45,
      description: 'Como el puente, pero con una pierna estirada en el aire. '
          'Mantén la cadera nivelada al subir.',
    ),
    ExerciseDef(
      id: 'glute_kickback', name: 'Patada de glúteo', photo: 'glute_kickback',
      primary: MuscleGroup.gluteos, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 15 c/pierna', restSeconds: 45,
      aliases: ['kickback', 'cuadrupedia'],
      description: 'En cuatro apoyos, empuja una pierna hacia atrás y arriba '
          'apretando el glúteo, sin arquear la zona lumbar.',
    ),

    // ── Gemelos ──────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'calf_raise', name: 'Elevación de talones', png: 'calf_raise',
      primary: MuscleGroup.gemelos, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '4 x 20', restSeconds: 45,
      aliases: ['pantorrillas', 'calf raise'],
      description: 'De pie en el borde de un escalón. Sube los talones lo más '
          'alto posible y baja lento hasta sentir el estiramiento.',
    ),
    ExerciseDef(
      id: 'machine_calf_raise', name: 'Elevación de gemelos',
      photo: 'machine_calf_raise',
      primary: MuscleGroup.gemelos, equipment: Equipment.machine,
      defaultSets: '4 x 15-20', restSeconds: 45,
      aliases: ['pantorrillas', 'calf raise'],
      description: 'En la máquina de gemelos, eleva los talones contrayendo las '
          'pantorrillas y baja hasta el estiramiento completo.',
    ),
    ExerciseDef(
      id: 'seated_calf_raise', name: 'Gemelos sentado',
      photo: 'seated_calf_raise',
      primary: MuscleGroup.gemelos, equipment: Equipment.machine,
      defaultSets: '3 x 15', restSeconds: 45,
      aliases: ['pantorrillas', 'sóleo'],
      description: 'Sentado con las rodillas bajo el apoyo. Eleva los talones y '
          'baja lento; trabaja más el sóleo.',
    ),

    // ── Core ─────────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'crunch', name: 'Crunch', photo: 'crunch',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 15-20', restSeconds: 45,
      aliases: ['abdominales', 'encogimientos'],
      description: 'Boca arriba con rodillas dobladas. Despega los hombros del '
          'suelo contrayendo el abdomen, sin jalar el cuello. Baja controlado.',
    ),
    ExerciseDef(
      id: 'plank', name: 'Plancha', photo: 'plank',
      primary: MuscleGroup.core, secondary: [MuscleGroup.hombros],
      equipment: Equipment.bodyweight, tracking: _dur,
      defaultSets: '3 x 30-45 seg', restSeconds: 45,
      aliases: ['plank', 'isométrico'],
      description: 'Apoya antebrazos y puntas de los pies con el cuerpo en '
          'línea recta. Aprieta abdomen y glúteos sin dejar caer la cadera.',
    ),
    ExerciseDef(
      id: 'side_plank', name: 'Plancha lateral', photo: 'side_plank',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '3 x 25 seg c/lado', restSeconds: 45,
      aliases: ['oblicuos'],
      description: 'Apoya un antebrazo y el borde del pie. Eleva la cadera '
          'formando una línea recta y mantén. Repite del otro lado.',
    ),
    ExerciseDef(
      id: 'leg_raise', name: 'Elevación de piernas', photo: 'leg_raise',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 12-15', restSeconds: 45,
      aliases: ['abdominal inferior'],
      description: 'Boca arriba, manos bajo los glúteos. Sube las piernas '
          'juntas hasta 90° y bájalas lento sin tocar el suelo.',
    ),
    ExerciseDef(
      id: 'russian_twist', name: 'Giro ruso', photo: 'russian_twist',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 20', restSeconds: 45,
      aliases: ['oblicuos', 'russian twist'],
      description: 'Sentado con el torso inclinado atrás y pies elevados o '
          'apoyados. Gira el tronco de lado a lado tocando el suelo con las '
          'manos.',
    ),
    ExerciseDef(
      id: 'bicycle_crunch', name: 'Bicicleta abdominal',
      photo: 'bicycle_crunch',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '3 x 30 seg', restSeconds: 45,
      aliases: ['bicicleta', 'oblicuos'],
      description: 'Boca arriba, manos tras la cabeza. Lleva un codo hacia la '
          'rodilla contraria mientras estiras la otra pierna. Alterna sin parar.',
    ),
    ExerciseDef(
      id: 'mountain_climber', name: 'Mountain climbers',
      photo: 'mountain_climber',
      primary: MuscleGroup.core,
      secondary: [MuscleGroup.cardio, MuscleGroup.hombros],
      equipment: Equipment.bodyweight, tracking: _dur,
      defaultSets: '3 x 30 seg', restSeconds: 45, avoid: _knee,
      aliases: ['escaladores', 'montañista'],
      description: 'En plancha alta, lleva las rodillas al pecho alternando de '
          'forma rápida y continua. Mantén la cadera nivelada y el core firme.',
    ),
    ExerciseDef(
      id: 'reverse_crunch', name: 'Crunch inverso', photo: 'reverse_crunch',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 15', restSeconds: 45,
      description: 'Boca arriba con las rodillas dobladas en el aire. Lleva las '
          'rodillas hacia el pecho despegando la cadera del suelo y baja lento.',
    ),
    ExerciseDef(
      id: 'dead_bug', name: 'Dead bug', photo: 'dead_bug',
      primary: MuscleGroup.core, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '3 x 10 c/lado', restSeconds: 45,
      aliases: ['bicho muerto'],
      description: 'Boca arriba, brazos al techo y rodillas a 90°. Estira un '
          'brazo y la pierna contraria sin despegar la zona lumbar del suelo.',
    ),
    ExerciseDef(
      id: 'cable_crunch', name: 'Abdominales en polea', photo: 'cable_crunch',
      primary: MuscleGroup.core, equipment: Equipment.cable,
      defaultSets: '3 x 15', restSeconds: 45,
      aliases: ['crunch polea', 'abdominales en máquina'],
      description: 'De rodillas frente a la polea alta con cuerda. Flexiona el '
          'tronco llevando los codos hacia los muslos y vuelve lento.',
    ),
    ExerciseDef(
      id: 'ab_wheel', name: 'Rueda abdominal', photo: 'ab_wheel',
      primary: MuscleGroup.core, equipment: Equipment.accessory,
      tracking: _rr, level: Level.intermediate,
      defaultSets: '3 x 8-12', restSeconds: 60, avoid: _back,
      aliases: ['ab roller'],
      description: 'De rodillas, rueda hacia adelante estirando el cuerpo sin '
          'arquear la espalda y vuelve contrayendo el abdomen.',
    ),
    ExerciseDef(
      id: 'hanging_leg_raise', name: 'Elevación de piernas colgado',
      photo: 'hanging_leg_raise',
      primary: MuscleGroup.core, equipment: Equipment.bars, tracking: _rr,
      level: Level.intermediate, defaultSets: '3 x 10-12', restSeconds: 60,
      description: 'Colgado de la barra, sube las piernas hasta 90° sin '
          'balancearte y baja controlado.',
    ),

    // ── Cardio ───────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'jumping_jack', name: 'Jumping jacks', png: 'jumping_jack',
      primary: MuscleGroup.cardio, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '3 x 40 seg', restSeconds: 20,
      avoid: _knee, aliases: ['saltos', 'tijeras'],
      description: 'Salta abriendo piernas y brazos a la vez y vuelve a la '
          'posición inicial. Mantén un ritmo constante.',
    ),
    ExerciseDef(
      id: 'burpee', name: 'Burpees', photo: 'pushup',
      primary: MuscleGroup.cardio,
      secondary: [MuscleGroup.pecho, MuscleGroup.cuadriceps],
      equipment: Equipment.bodyweight, tracking: _dur,
      level: Level.intermediate,
      defaultSets: '3 x 30 seg', restSeconds: 30, avoid: _knee,
      description: 'Agáchate, apoya las manos, salta con los pies atrás a '
          'plancha, haz una flexión opcional, vuelve los pies al pecho y salta '
          'arriba con los brazos extendidos.',
    ),
    ExerciseDef(
      id: 'star_jump', name: 'Saltos estrella', photo: 'star_jump',
      primary: MuscleGroup.cardio, secondary: [MuscleGroup.cuadriceps],
      equipment: Equipment.bodyweight, tracking: _dur,
      defaultSets: '3 x 30 seg', restSeconds: 30, avoid: _knee,
      aliases: ['star jump'],
      description: 'Desde media sentadilla, salta abriendo brazos y piernas en '
          'forma de estrella. Aterriza suave y repite.',
    ),
    ExerciseDef(
      id: 'jump_rope', name: 'Saltar la cuerda', photo: 'jump_rope',
      primary: MuscleGroup.cardio, secondary: [MuscleGroup.gemelos],
      equipment: Equipment.accessory, tracking: _dur,
      defaultSets: '5 x 1 min', restSeconds: 30, avoid: _knee,
      aliases: ['comba', 'cuerda'],
      description: 'Saltos cortos sobre la punta de los pies, girando la cuerda '
          'con las muñecas y los codos pegados al cuerpo.',
    ),
    ExerciseDef(
      id: 'treadmill_run', name: 'Cinta o elíptica', photo: 'treadmill_run',
      primary: MuscleGroup.cardio, equipment: Equipment.machine,
      tracking: _dur, defaultSets: '15 min', restSeconds: 0,
      aliases: ['trotar', 'correr', 'treadmill', 'trote'],
      description: 'Trote a ritmo moderado donde puedas hablar con esfuerzo. '
          'Puedes alternar 2 min rápido y 1 min suave.',
    ),
    ExerciseDef(
      id: 'treadmill_walk', name: 'Caminata inclinada', photo: 'treadmill_walk',
      primary: MuscleGroup.cardio, equipment: Equipment.machine,
      tracking: _dur, defaultSets: '20 min', restSeconds: 0,
      aliases: ['caminar', 'cinta'],
      description: 'Camina rápido en la cinta con 6-12% de inclinación, sin '
          'afirmarte de las barras. Cardio de bajo impacto.',
    ),
    ExerciseDef(
      id: 'elliptical', name: 'Elíptica', photo: 'elliptical',
      primary: MuscleGroup.cardio, equipment: Equipment.machine,
      tracking: _dur, defaultSets: '15 min', restSeconds: 0,
      description: 'Ritmo constante moderado usando brazos y piernas. Bajo '
          'impacto para las rodillas.',
    ),
    ExerciseDef(
      id: 'stationary_bike', name: 'Bicicleta estática',
      photo: 'stationary_bike',
      primary: MuscleGroup.cardio, equipment: Equipment.machine,
      tracking: _dur, defaultSets: '15 min', restSeconds: 0,
      aliases: ['spinning', 'bici'],
      description: 'Ajusta el sillín a la altura de la cadera. Pedalea a ritmo '
          'moderado; puedes hacer intervalos de 30 seg fuerte y 1 min suave.',
    ),

    // ── Movilidad ────────────────────────────────────────────────────────
    ExerciseDef(
      id: 'cat_cow', name: 'Gato-camello', photo: 'cat_cow',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _rr, defaultSets: '10 reps', restSeconds: 30,
      aliases: ['cat cow', 'columna'],
      description: 'En cuatro apoyos, alterna arquear la espalda hacia el techo '
          'y hundirla hacia el suelo, siguiendo la respiración.',
    ),
    ExerciseDef(
      id: 'childs_pose', name: 'Postura del niño', photo: 'childs_pose',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '45 seg', restSeconds: 15,
      aliases: ['yoga', 'relajación'],
      description: 'De rodillas, siéntate sobre los talones y estira los brazos '
          'al frente apoyando la frente en el suelo. Respira lento.',
    ),
    ExerciseDef(
      id: 'breathing', name: 'Respiración profunda', photo: 'childs_pose',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '2 min', restSeconds: 0,
      aliases: ['relajación', 'calma'],
      description: 'En postura del niño, sentado o acostado. Inhala por la '
          'nariz 4 seg, mantén 2 seg y exhala por la boca 6 seg, relajando el '
          'cuerpo.',
    ),
    ExerciseDef(
      id: 'hamstring_stretch', name: 'Estiramiento de isquiotibiales',
      photo: 'hamstring_stretch',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '30 seg c/lado', restSeconds: 15,
      aliases: ['femorales', 'flexibilidad'],
      description: 'Acostado, lleva una pierna estirada hacia ti tomándola por '
          'detrás del muslo. Mantén sin rebotar.',
    ),
    ExerciseDef(
      id: 'hip_flexor_stretch', name: 'Estiramiento de flexores de cadera',
      photo: 'hip_flexor_stretch',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '30 seg c/lado', restSeconds: 15,
      aliases: ['psoas', 'cadera'],
      description: 'En posición de caballero (una rodilla en el suelo), lleva '
          'la cadera hacia adelante apretando el glúteo de atrás.',
    ),
    ExerciseDef(
      id: 'chest_stretch', name: 'Estiramiento de pecho',
      photo: 'chest_stretch',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '30 seg c/lado', restSeconds: 15,
      description: 'Apoya el antebrazo en un marco de puerta y gira el cuerpo '
          'hacia el lado contrario hasta sentir el pecho estirado.',
    ),
    ExerciseDef(
      id: 'shoulder_stretch', name: 'Estiramiento de hombros',
      photo: 'shoulder_stretch',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '30 seg c/lado', restSeconds: 15,
      description: 'Cruza un brazo frente al pecho y empújalo suave con el otro '
          'brazo. Mantén los hombros relajados.',
    ),
    ExerciseDef(
      id: 'neck_stretch', name: 'Estiramiento de cuello y hombros',
      photo: 'neck_stretch',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '2 min', restSeconds: 15,
      aliases: ['cuello', 'trapecio'],
      description: 'Inclina la cabeza hacia un lado ayudándote suave con la '
          'mano. Mantén 20-30 seg por lado y termina con círculos de hombros.',
    ),
    ExerciseDef(
      id: 'worlds_greatest', name: 'Estiramiento completo (world\'s greatest)',
      photo: 'worlds_greatest',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _rr, level: Level.intermediate,
      defaultSets: '5 c/lado', restSeconds: 15,
      aliases: ['calentamiento', 'movilidad completa'],
      description: 'Desde una zancada, apoya la mano del lado de la pierna '
          'adelantada en el suelo, baja el codo y luego gira el torso abriendo '
          'el brazo al techo.',
    ),
    ExerciseDef(
      id: 'spinal_twist', name: 'Rotación de columna', photo: 'spinal_twist',
      primary: MuscleGroup.movilidad, equipment: Equipment.bodyweight,
      tracking: _dur, defaultSets: '30 seg c/lado', restSeconds: 15,
      aliases: ['rotación de cadera', 'torsión'],
      description: 'Sentado o acostado, gira el tronco hacia un lado con '
          'suavidad mientras la cadera se mantiene fija. Respira profundo.',
    ),
  ];

  static final Map<String, ExerciseDef> _byId = {for (final e in all) e.id: e};

  /// Claves de ilustraciones antiguas → id de la biblioteca. Sirve para que
  /// sesiones guardadas antes de la biblioteca también muestren fotos.
  static const Map<String, String> _legacyAlias = {
    'bicep_curl': 'db_curl',
    'row': 'barbell_row',
    'run': 'treadmill_run',
    'shoulder_press': 'db_shoulder_press',
    'stretch': 'hamstring_stretch',
  };

  static ExerciseDef? byId(String? id) => id == null ? null : _byId[id];

  /// Resuelve un `pose` (id de biblioteca o clave antigua) a su definición.
  static ExerciseDef? resolve(String? pose) {
    if (pose == null) return null;
    return _byId[pose] ?? _byId[_legacyAlias[pose]];
  }

  /// Rutas de imagen para un `pose`.
  static ExerciseMedia mediaFor(String pose) {
    final def = resolve(pose);
    if (def?.photo != null) {
      final p = def!.photo!;
      return ExerciseMedia(frames: [
        'assets/exercises/photos/${p}_0.jpg',
        'assets/exercises/photos/${p}_1.jpg',
      ]);
    }
    if (def?.png != null) {
      return ExerciseMedia(still: 'assets/exercises/${def!.png}.png');
    }
    return ExerciseMedia(still: 'assets/exercises/$pose.png');
  }

  /// Normaliza texto para búsquedas: minúsculas y sin tildes.
  static String norm(String s) => s
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ñ', 'n')
      .replaceAll('ü', 'u')
      .trim();

  /// Busca ejercicios por texto, grupo muscular y equipamiento.
  /// Con texto, también encuentra por músculo secundario y sinónimos.
  static List<ExerciseDef> search({
    String query = '',
    MuscleGroup? muscle,
    EquipmentAccess? access,
  }) {
    final q = norm(query);
    final words = q.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final result = all.where((e) {
      if (access != null && !access.allows(e.equipment)) return false;
      if (muscle != null && !e.muscles.contains(muscle)) return false;
      if (words.isEmpty) return true;
      final hay = norm([
        e.name,
        ...e.aliases,
        ...e.muscles.map((m) => m.label),
        e.equipment.label,
      ].join(' '));
      return words.every(hay.contains);
    }).toList();
    // Primero los que tienen el músculo como principal.
    if (muscle != null) {
      result.sort((a, b) =>
          (a.primary == muscle ? 0 : 1).compareTo(b.primary == muscle ? 0 : 1));
    }
    return result;
  }

  /// Alternativas para reemplazar un ejercicio: mismo músculo principal,
  /// respetando el equipamiento disponible si se indica.
  static List<ExerciseDef> alternativesFor(
    ExerciseDef def, {
    EquipmentAccess? access,
  }) {
    final list = all
        .where((e) =>
            e.id != def.id &&
            e.primary == def.primary &&
            (access == null || access.allows(e.equipment)))
        .toList();
    // Primero los del mismo tipo (compuesto/aislado).
    list.sort((a, b) => (a.compound == def.compound ? 0 : 1)
        .compareTo(b.compound == def.compound ? 0 : 1));
    return list;
  }
}
