/// Pruebas de humo de las pantallas nuevas (buscador, editor, generador y plan
/// semanal) en tamaño de teléfono: detectan desbordes de layout y
/// excepciones. No requieren Firebase (sin sesión, la IA cae a reglas).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigoriafit/data/workouts.dart';
import 'package:vigoriafit/models/workout.dart';
import 'package:vigoriafit/pages/exercise_picker_page.dart';
import 'package:vigoriafit/pages/routine_builder_page.dart';
import 'package:vigoriafit/pages/routine_generator_page.dart';
import 'package:vigoriafit/pages/week_plan_page.dart';
import 'package:vigoriafit/pages/workout_detail_page.dart';
import 'package:vigoriafit/pages/workout_page.dart';
import 'package:vigoriafit/services/store.dart';
import 'package:vigoriafit/widgets/exercise_image.dart';

Future<void> _pumpPhone(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1080, 2340); // 360 x 780 dp
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('Buscador: filtra, busca y selecciona varios', (tester) async {
    await _pumpPhone(tester, const ExercisePickerPage());
    expect(find.text('Agregar ejercicios'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'remo');
    await tester.pump();
    expect(find.text('Remo con barra'), findsOneWidget);
    expect(find.text('Press banca'), findsNothing);

    await tester.tap(find.text('Remo con barra'));
    await tester.pump();
    await tester.tap(find.text('Remo con mancuerna'));
    await tester.pump();
    expect(find.text('Agregar 2 ejercicios'), findsOneWidget);
  });

  testWidgets('Editor: muestra ejercicios y edita series', (tester) async {
    final base = Workouts.byId('gym_upper')
        .copyWith(id: '${Workout.customPrefix}test');
    await _pumpPhone(tester, RoutineBuilderPage(initial: base));
    expect(find.text('Press banca'), findsOneWidget);
    expect(find.textContaining('6 ejercicios'), findsOneWidget);

    await tester.tap(find.text('Press banca'));
    await tester.pumpAndSettle();
    expect(find.text('Series'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.remove_circle_outline_rounded));
    await tester.pump();
    expect(find.textContaining('Quedará: 3 x 8-10'), findsOneWidget);
    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('3 x 8-10 · descanso 90s'), findsOneWidget);
  });

  testWidgets('Generador: arma rutina (sin Firebase cae a reglas)', (tester) async {
    await _pumpPhone(tester, const RoutineGeneratorPage());
    await tester.tap(find.text('Pecho, espalda y hombros'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Generar rutina'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Generar rutina'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Guardar en mis rutinas'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Reglas'), findsOneWidget);
    expect(find.textContaining('reglas locales'), findsOneWidget);
  });

  testWidgets('Pestaña Entreno: muestra Mis rutinas y catálogo', (tester) async {
    await _pumpPhone(tester, const WorkoutTab());
    expect(find.text('Mis rutinas'), findsOneWidget);
    expect(find.text('Crear con IA'), findsOneWidget);
    expect(find.text('Armar a mano'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Rutinas sugeridas'), 200,
        scrollable: find.byType(Scrollable).first);
  });

  testWidgets('Detalle de rutina del catálogo: ofrece personalizar', (tester) async {
    await _pumpPhone(tester, WorkoutDetailPage(workout: Workouts.byId('home_fullbody')));
    expect(find.byIcon(Icons.copy_all_rounded), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
    expect(find.byType(ExerciseImage), findsWidgets);
  });

  testWidgets('Hoja de técnica: foto animada alterna cuadros', (tester) async {
    await _pumpPhone(tester, const ExercisePickerPage(single: true));
    await tester.tap(find.byIcon(Icons.info_outline_rounded).first);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Sugerido:'), findsOneWidget);
    Image frame() => tester.widget<Image>(find.descendant(
        of: find.byWidgetPredicate((w) => w is ExerciseImage && w.animate),
        matching: find.byType(Image)).last);
    final first = (frame().image as AssetImage).assetName;
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 400));
    final second = (frame().image as AssetImage).assetName;
    expect(first, endsWith('_0.jpg'));
    expect(second, endsWith('_1.jpg'));
    Navigator.of(tester.element(find.textContaining('Sugerido:'))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('Plan semanal: respeta días y permite cambiarlos', (tester) async {
    expect(AppStore.instance.profile.daysPerWeek, 3);
    await _pumpPhone(tester, const WeekPlanPage());
    await tester.pumpAndSettle();
    expect(find.text('3 días de entreno · 4 de descanso'), findsOneWidget);

    // Agrega el sábado → aparece el botón y el plan pasa a 4 días.
    await tester.tap(find.text('S'));
    await tester.pump();
    expect(find.text('4 días por semana'), findsOneWidget);
    await tester.tap(find.text('Actualizar mi plan'));
    await tester.pumpAndSettle();
    expect(find.text('4 días de entreno · 3 de descanso'), findsOneWidget);
    expect(AppStore.instance.weekPlan!.trainingDays, [0, 2, 4, 5]);
  });
}
