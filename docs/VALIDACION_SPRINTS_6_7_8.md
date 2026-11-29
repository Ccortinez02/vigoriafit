# Validación de sprints 6, 7 y 8 — VigoriaFit

Fecha: **29 de noviembre de 2026**, zona America/Santiago. Rama inicial y final: `main`. Commit base: `56253efd5ecdc79b32ea5f31db689b023778f9c7` (merge PR #12). El árbol estaba limpio al comenzar. Esta validación incluye cambios locales posteriores, sin commit, push, merge, despliegue ni modificaciones de facturación. No se borraron datos de producción.

## Veredicto

| Sprint | ¿Puede cerrarse? | Motivo |
|---|---|---|
| 6 | **No** | Regresiones de peso, ubicación, progresión y logros corregidas y probadas localmente; faltan recorridos nativos, permisos reales y persistencia/sincronización completa del historial entre instalaciones. |
| 7 | **No** | Modelo compatible documentalmente y lógica de coach/parser probada; quedan defectos en edición/unidades y guardado del escáner, y no se acreditó una solicitud real al proveedor en esta ejecución. |
| 8 | **No** | Reglas locales probadas, pero eliminación completa no garantizada: referencias residuales y política de grupos propietarios pendiente. Faltan integración nativa, distribución, evidencia de despliegue y piloto ≥15 participantes. |

**No se interpreta una suite verde como aceptación E2E.** Los tests con adaptadores/repositories falsos no demuestran conexión con Gemini ni persistencia real de Flutter en Firebase. Las pruebas de reglas sí utilizan Firestore Emulator y las reglas reales del repositorio, pero su autenticación por claims simulados no equivale a Google Sign-In real.

## Entorno y alcance

- Flutter **3.41.9**, Dart **3.11.5**, macOS **26.6.2 arm64**, Xcode **27.2**, CocoaPods **1.16.2**, Firebase CLI **15.0.0**.
- Java predeterminado: **8**. Java **21** ya instalado en `/opt/homebrew/opt/openjdk@21`; usado solo en el entorno de los comandos de emuladores, sin cambiar la configuración global.
- Android SDK y `adb`: no disponibles; `flutter build apk` confirma el bloqueo. Flutter tiene Android deshabilitado en sus feature flags.
- Simulador iPhone 18 Pro / iOS 27.0, ID `497AFAF8-1A12-4152-AE0B-3F21FD23D50C`: arrancado y observado en Device Hub. No había dispositivo físico conectado utilizable. macOS aparece como dispositivo, pero el proyecto no tiene plataforma macOS configurada en Firebase.
- Se leyó `docs/SPRINT_6.md`, `SPRINT_7.md`, `SPRINT_8.md`, código, pruebas y documentación de validaciones. No se encontró `AGENTS.md` en el repositorio ni en sus directorios ascendientes examinados.
- Firestore/Auth locales: proyecto **`demo-vigoriafit`**, puertos `8080`/`9099`, inicialmente libres. Solo emuladores Auth/Firestore, sin exportación/importación de producción. Las suites que limpian Firestore se ejecutaron con `--test-concurrency=1`; no se ejecutaron simultáneamente suites de integración que limpian los mismos datos.
- Dependencias: `flutter pub get` completó. Se habilitó `integration_test` y se actualizaron los locks correspondientes, sin `pub upgrade`. El build sincronizó dependencias CocoaPods ya declaradas en Flutter.
- Durante la compilación nativa se agotó el disco: Dart devolvió **`No space left on device`**. Se observaron menos de 400 MiB libres. Se eliminaron únicamente 2.882 archivos generados de compilación x86_64 (`.o/.dia/.d`) de esta ejecución, recuperando aproximadamente 0,35 GiB; no se limpiaron documentos, fuentes ni cachés generales del usuario.

## Evidencias y comandos

Directorio: [`../validation/sprints_6_7_8/`](../validation/sprints_6_7_8/). Los archivos `.log` son evidencia local ignorada por Git; los resúmenes `.txt`, el manifiesto de hashes y este documento son versionables. Los resultados anteriores a las correcciones se conservan por separado.

| Comprobación | Comando / evidencia | Resultado observado |
|---|---|---|
| Estado inicial | `git status -sb`, `git log`, `git rev-parse HEAD` | `main`, árbol limpio, commit indicado arriba |
| Analyzer inicial | `flutter analyze` → `analyze_before.log` | 30 diagnósticos: 2 errores por `integration_test` deshabilitado |
| Flutter inicial | `flutter test --reporter expanded` → `flutter_before.log` | **226 pruebas pasan**; el dato histórico de 224 ya no coincide |
| Regresiones antes de corregir | `regressions_before.log` | 9 fallos nuevos: persistencia de peso, entradas inválidas, infinito en progresión y respuesta antigua del coach |
| Ubicación antes | `flutter test test/places_validation_test.dart` → `places_before.log` | 3 pasan, 1 falla: excepción de plataforma escapaba del servicio |
| Parser antes | `flutter test test/food_analysis_test.dart` → `parser_before.log` | 20 pasan, 4 fallan: infinitos, nombre vacío y unidad no soportada |
| Logros antes | `flutter test test/weight_store_test.dart` → `achievements_before.log` | 19 pasan, 1 falla: comida manual desbloqueaba logro de escaneo |
| Reglas iniciales | `firebase emulators:exec --project demo-vigoriafit --only auth,firestore 'node --test --test-concurrency=1 test/firestore/*.test.cjs'` → `rules_before.log` | **46/47**; test de eliminación de asignación desactualizado |
| Reglas finales | `node --test --test-concurrency=1 test/firestore/*.test.cjs` con emuladores aislados activos → `rules_final.log` | **49/49**, incluidos aiSource/timestamps y startAt futuro |
| Flutter final | `flutter test --reporter expanded` → `flutter_final.log` | Ver resumen final de ejecución al final del documento |
| Analyzer final | `flutter analyze` → `analyze_final.log` | Ver resumen final; no usar solo `flutter analyze lib/` |
| Android debug | `flutter build apk --debug` → `build_android_debug.log` | Falla: **No Android SDK found** |
| Android release | `flutter build apk --release` → `build_android_release.log` | Falla: **No Android SDK found** |
| iOS debug simulador | `flutter build ios --simulator --debug --dart-define=USE_EMULATOR=true` → `build_ios_debug.log` | Falla: **Command CompileC failed with a nonzero exit code**, tras 707,3 s de Xcode; pod install completó |
| Fallo adicional de entorno | `parser_places_after.log` | Compilador Dart no pudo escribir `output.dill`: `errno = 28`, disco lleno. No se cuenta como fallo funcional del parser |
| iOS release / IPA | No ejecutado tras el bloqueo de almacenamiento/build nativo | No hay artefacto release ni distribuible acreditado; un `.app` antiguo en `build/` no prueba este commit |
| Integración Flutter nativa | `integration_test/emulator_offline_test.dart` ampliado | Preparado, **no ejecutado** por bloqueo de compilación/espacio; no se cuentan sus aserciones como aprobadas |
| IA real | `integration_test/ai_provider_smoke_test.dart` | Preparado con opt-in `QA_REAL_AI=true`; **no ejecutado**, ninguna respuesta real acreditada |
| Interfaz nativa | Device Hub muestra el simulador arrancado | No se abrió el binario antiguo como si representara el código actual; recorridos de la app pendientes |

El error genérico `CompileC` no identifica por sí solo su causa raíz. El disco lleno se reprodujo explícitamente en Dart durante esta misma validación y bloquea nuevos builds. Debe repetirse el build con espacio suficiente antes de atribuirle una causa exclusivamente de código o de almacenamiento.

## Matriz de requisitos

Estados: **V** = Validado en el nivel de prueba especificado; **P** = Implementado, pendiente de validación completa; **F** = Fallando; **B** = Bloqueado por dependencia externa. Una V de lógica no significa V de recorrido completo. Referencias de pruebas: `test/` y `integration_test/` del repositorio.

### Sprint 6

| ID / requisito | Implementación | Prueba / evidencia | Estado |
|---|---|---|---|
| S6-P01 Crear/editar/eliminar peso | `AppStore.addWeight/updateWeight/deleteWeight` | `weight_store_test.dart`, métodos reales | **V**, memoria y repositorio falso |
| S6-P02 Una medición por día, orden | Store: deduplicación por `dayKey`, orden al añadir/cargar | `weight_store_test`, `weight_edit_test` (este último contiene simulaciones; no basta solo) | **V** deduplicación real; **P** todos los límites temporales/zona horaria |
| S6-P03 Valores 0, negativos, ≥500, NaN, ±∞ | Validación de alta; edición ya validaba | Nuevas regresiones de alta y tests de edición | **V**, servicio; falta recorrido de teclado nativo |
| S6-P04 Perfil coherente al editar último peso o borrar dejando otro | `_persistWeightChange`, `saveProfile` | Repositorio falso con copias independientes + caché + reinicio | **V**, corregido |
| S6-P05 Borrar última medición | Historial queda vacío; perfil conserva último peso conocido | Test real de `lastWeight == null` | **V** comportamiento actual; documentar esta semántica, no se inventó un peso nuevo |
| S6-P06 Reinicio y cambio de sesión | AccountPreferences por UID | `weight_store`, `account_isolation`, `persistence_restart` | **V**, preferencias/repository de prueba |
| S6-P07 Offline y reintento | Historial local + perfil borrador + pendingWrite | Regresión con fallo remoto y recuperación al reabrir | **V**, fallo simulado; **B** desconexión real en dispositivo |
| S6-P08 Sincronización real y entre instalaciones | Perfil remoto; historial de pesos solo SharedPreferences | Inspección de Store y ProfileRepository; integración pendiente | **P/F**: no existe sincronización remota del historial completo |
| S6-C01 Historial/gráfico del ejercicio correcto y estados vacíos | `progress_page.dart`, historial por nombre de ejercicio | Inspección del flujo desde sesiones; tests de sesiones | **P**, falta interacción del selector/gráfico nativo |
| S6-C02 Orden temporal y kg/lb sin modificar kg internos | Historial invertido para gráfico; `UnitSystem` | `progression_test`, `unit_system_test` | **V**, cálculo; **P** gráfico y cambio de unidades en UI |
| S6-C03 insufficient/increase/maintain/decrease | `ProgressionEngine.suggest` | Tests del motor real, incrementos métrico/imperial | **V** |
| S6-C04 Exclusión de NaN/∞/cero | Motor y gráfico filtran finitos >0 | Regresión de infinito del motor; inspección del mismo filtro en gráfico | **V** motor; **P** validación de entrada de cargas desde UI |
| S6-U01 Permisos concedido/denegado/permanente, GPS apagado | `Places.currentPositionWithReason` | `places_validation_test`, plugin sustituido por plataforma falsa | **V** ramas del servicio; **B** diálogos reales |
| S6-U02 Timeout y última posición conocida | `_lastPositionOr` | Tests con/sin última posición | **V**, simulados |
| S6-U03 Excepciones sin quedar bloqueado | Servicio captura errores de chequeo y fallback; UI distingue error | Regresión de excepción + análisis del manejo UI | **V** servicio; **P** pantalla nativa |
| S6-U04 Ajustes y reintento | `places_page.dart` llama ajustes de app/GPS | Revisión de handlers | **P**, no se verificó el SO |
| S6-U05 Barrio manual sin GPS/red | Coordenadas incorporadas + assets locales | Test de `Places.search` lee asset real sin HTTP; picker revisado | **V** búsqueda offline; **P** picker nativo |
| S6-U06 Radio máximo/distancias/orden | UI `.clamp(1,30)`, Haversine y sort | Test real: radio 5 km y orden ascendente; revisión de tope 30 | **V** búsqueda; **P** selector de máximo en UI |
| S6-L01 Condiciones de logros | `Achievements` | Test real de escaneo manual vs IA y cinco mediciones; tests viejos copian parte de la lógica | **V** casos nuevos; **P** todas las fronteras de los 12 logros |
| S6-L02 Idempotencia/reinicio/UID | `checkNewAchievements`, preferencias por cuenta | Tests sobre AppStore real | **V**, local |
| S6-L03 Invocación desde aplicación | `RootPage` → `AchievementNotifications` → Store | Widget real prueba anuncio y no repetición | **V**, widget; **B** recorrido nativo |

### Sprint 7

| ID / requisito | Implementación | Prueba / evidencia | Estado |
|---|---|---|---|
| S7-C01 Configuración AI Logic/App Check | `ai_config.dart`, `main.dart`, `GeminiAdapter` | Inspección: debug en desarrollo, App Attest/Play Integrity en release | **P**; no verifica registro/enforcement del proyecto |
| S7-C02 Modelo vigente | Constante `gemini-3.5-flash-lite` | Documentación oficial consultada el 29/11/2026 | **V**, compatibilidad documental, no disponibilidad efectiva de la cuenta |
| S7-C03 Consulta real sintética | Prueba opt-in de proveedor | No ejecutada por build nativo bloqueado | **B** |
| S7-C04 Historial limitado, nueva conversación, respuestas antiguas | `CoachService` | Adaptador capturador comprueba historial y clear; request IDs concurrentes; regresión clear pendiente | **V**, lógica con adaptador falso |
| S7-C05 Dispose/cancelación | `_disposed`, invalidación de request ID | Test con respuesta retrasada | **V**, descarte lógico; la petición de red no se aborta físicamente |
| S7-C06 Cambio de sesión durante solicitud | UI dispone coach al salir; servicio no recibe explícitamente epoch de sesión | Inspección, sin recorrido A→B durante solicitud | **P**, no garantizar aislamiento E2E solo por dispose |
| S7-C07 Timeout/red/cuota/config/blocked/respuesta inválida | Adaptador clasifica; servicio muestra error/fallback | `coach_test`, errores inyectados | **V**, manejo de errores simulados; **B** respuestas reales del proveedor |
| S7-C08 Fallback identificado | `fromAi=false`, etiquetas locales en CoachTab | Tests y revisión UI | **V** servicio; **P** representación nativa |
| S7-C09 Contexto sin nombre/UID/email/salud/alergias | `_buildContext` usa lista acotada | Nuevo test captura prompt dinámico con nombre centinela; revisión de campos | **V** construcción de contexto; el texto escrito libremente por el usuario sí se transmite |
| S7-C10 Resistencia a jailbreak | Instrucción del sistema y tratamiento `blocked` | Tests inyectan `AiError.blocked` | **P**: no es una prueba adversarial real del modelo |
| S7-E01 Consentimiento antes de foto | `_consentCard` antes de `_analyze` | Inspección de flujo | **P**, falta prueba real de envío/consentimiento |
| S7-E02 Cámara/galería/permisos/cancelación | ImagePicker + permisos iOS | Código revisado; falta ejecución nativa | **B** |
| S7-E03 picking→analyzing→reviewing→saving | Enum y handlers del scanner | Revisión: picking se fija después de obtener imagen; hay huecos en concurrencia/dispose | **P/F**, ver hallazgos |
| S7-E04 Análisis de imagen real | GeminiAdapter multimodal | No ejecutado | **B** |
| S7-E05 JSON válido/inválido y sin comida | `_parseAnalysis` real | `food_analysis_test`: estructura, límite de 5, vacío, inválidos y nuevas regresiones | **V**, parser; **B** imagen sin comida contra proveedor |
| S7-E06 Editar nombre/cantidad/unidad | `_EditableProposal`, dropdown | Inspección: unidad cambia sin conversión ni masa/densidad de referencia | **F** |
| S7-E07 Nutrientes al cambiar cantidad/unidad | Escala cantidad/refQty, sin conversión de unidad | Modelo proporcional probado; revisión del scanner | **V** fórmula misma unidad; **F** cambio de unidades |
| S7-E08 Catálogo y aiSource | Matching por palabras, snapshot; marca IA añadida para match catálogo | Parser prueba matching básico; revisión del guardado | **P**; preview usa nutrientes IA, guardado de catálogo usa otros valores |
| S7-E09 Guardado visible y totales | FoodService + Nutrición | Tests reales de FoodService y totales, sin UI scanner→Nutrición | **V** servicio local; **P** recorrido completo |
| S7-E10 Doble toque/reintento/fallo parcial | IDs estables por propuesta | FoodService idempotente probado; `_save` no tiene guard inicial y los controles de edición siguen activos | **P/F**, no acreditado bajo interacción concurrente |
| S7-E11 Persistencia y aislamiento | FoodService por UID + reglas owner | Pruebas locales y reglas; falta scanner durante cambio A→B | **P** E2E |

Fuente oficial: [modelos compatibles con Firebase AI Logic](https://firebase.google.com/docs/ai-logic/models). El modelo configurado figura como generalista multimodal con salida de texto/JSON. La misma página informa enforcement automático de App Check desde el 2 de noviembre de 2026; por ello los comentarios antiguos sobre llamadas sin enforcement no acreditan la configuración actual. No se provisionó AI Logic ni se cambiaron tokens/enforcement durante esta auditoría.

### Sprint 8

| ID / requisito | Implementación | Prueba / evidencia | Estado |
|---|---|---|---|
| S8-D01 Cancelación/contraseña vacía/reauth fallida | `SettingsPage._deleteAccountFlow` | Prueba nueva sobre widget real preparada en integración; tests viejos son reproducciones locales | **B** nativo; no validado por los tests históricos |
| S8-D02 Email/password y Google | Reauth con credential / provider | Revisión de ramas; Google requiere proveedor externo | **P/B** |
| S8-D03 Borrado real en Auth/Firestore Emulator | `AppStore.deleteAccount` | Nuevo test usa método real y cuenta sintética | **B**, no ejecutado |
| S8-D04 >400 documentos por colección | Batches `.limit(400)` en bucle | Fixture de 401 por cada una de tres colecciones | **P**, no contar fixture sin ejecución como éxito |
| S8-D05 Perfil privado/raíz/Auth | Deletes y `user.delete()` | Reglas permiten al propietario; falta ejecución completa del cliente | **P** |
| S8-D06 Caché/listeners/escrituras pendientes/no recreación | clearAll antes de borrar Auth; sin barrera global de escrituras | Revisión de colas y listeners; integración preparada | **F/P**: ausencia de coordinación, carrera no reproducida nativamente |
| S8-D07 Memberships/completions/grupos/invitaciones/UID | Solo membership de `_groupId` | Inventario de colecciones y reglas; prueba residual preparada | **F**, algoritmo omite referencias; sin promesa de cero residuos |
| S8-D08 Fallos parciales y reintento | Operaciones separadas, catch de membership ignora error | Revisión; sin estado persistente de eliminación/reanudación | **P/F**, falta validación y diseño de recuperación |
| S8-D09 Grupos del entrenador y terceros | Cliente no puede borrar grupos; política histórica deja huérfanos | Reglas niegan delete; documentación Sprint 8 | **B**, decisión de política/servidor antes de cualquier borrado destructivo |
| S8-O01 Firebase inicia en Android/iOS | Opciones de ambas plataformas existen | Android sin SDK; iOS build falló | **B**, existencia de opciones no demuestra inicialización |
| S8-O02 startAt conserva fecha/futuro/endAt válido | TrainerService + reglas | 49 reglas finales incluyen fecha +3 días y rechazo endAt igual | **V**, Firestore Emulator; **P** UI de fechas |
| S8-O03 Snapshot asignado al iniciar | `join_group_page.dart:538` llama `workoutFromSnapshot` | Tests del modelo + inspección del callsite | **V** modelo; **P** recorrido de alumno |
| S8-O04 Adherencia por días únicos y tope | `GroupMember.recordCompletion`, UI clamp | Tests reales del modelo; test de clamp histórico aislado no basta para UI | **V** días únicos; **P** porcentaje mostrado E2E |
| S8-O05 aiSource/timestamps/autorización | Reglas reales y conversión Firestore en FoodService | 49 pruebas emuladas, acceso ajeno denegado | **V** casos cubiertos; tipo/tamaño de aiSource no validado por reglas |
| S8-E01 Builds debug/release/distribuible | Android/iOS | Logs anteriores | **B**; ningún artefacto nuevo distribuible acreditado |
| S8-E02 Despliegue real de reglas | Documentación dice pendiente | No hay evidencia nueva de release desplegada vinculada a hash de reglas | **P/B**, no se desplegó |
| S8-E03 Piloto ≥15 y métricas | Docs de piloto/KPI | Existe planilla histórica de 30 tiempos, no acredita 15 participantes | **P/B**; no se fabricaron mediciones, sujetos ni aprobaciones |

## Hallazgos, reproducción y correcciones

| Hallazgo | Severidad | Evidencia / reproducción | Estado |
|---|---|---|---|
| H01 integration_test comentado | Alta, bloquea analyzer/integración | `pubspec.yaml`; ejecutar analyzer inicial produce URI inexistente y binding indefinido | **Corregido**: dependencia habilitada y lock actualizado |
| H02 update/delete de peso no persistían perfil | Alta | `store.dart:998/1008`; añadir 70, editar 72, consultar copia del repositorio/caché: seguía 70. Borrar último dejando 65 tampoco persistía el perfil | **Corregido** usando el mismo camino de guardado de perfil y caché del historial |
| H03 Alta de peso aceptaba datos inválidos | Alta | `store.dart:904`; pasar 0, -1, 500, NaN o infinito | **Corregido**, validación antes de mutar |
| H04 Perfil e historial divergían tras fallo remoto de peso | Alta | Actualizar offline y reabrir sesión; el borrador de perfil sobrevivía, el historial no necesariamente | **Corregido**: historial y perfil locales conservan el mismo borrador; remoto queda sin confirmar y el error sigue propagándose. Test antiguo reforzado para comprobar remoto anterior, local nuevo y reinicio coherente |
| H05 Infinito rompe formato de progresión | Media | `ProgressionEngine.suggest([50, infinity])` → formato/round inválido | **Corregido**: filtrar finitos en motor y gráfico |
| H06 Excepciones GPS escapaban antes del try/fallback | Media | Plataforma lanza al consultar servicio o última posición | **Corregido**: captura global, fallback seguro y estado UI error |
| H07 Nueva conversación aceptaba respuesta anterior | Media | `send()` con delay, `clearHistory()`, esperar respuesta | **Corregido**: clear invalida request ID además de vaciar historial |
| H08 JSON del scanner aceptaba infinitos/nombre vacío/unidad incompatible | Media | Parser real con qty o kcal `1e309`, nombre blanco o `unit:caja` | **Corregido**: rechazar como invalidResponse; no se afirma que la edición posterior de la UI tenga esta misma protección |
| H09 Logros sin llamada desde la app y conteo manual como escaneo | Media | `rg checkNewAchievements lib` antes solo encontraba definición; añadir comida manual desbloqueaba scan_first | **Corregido**: listener real integrado en RootPage, tests del widget/idempotencia y filtro por aiSource; scanner marca también coincidencias de catálogo. Registros antiguos sin origen no se reclasifican por adivinación |
| H10 Test de delete assignment contrario al requisito actual | Media, defecto del test | 46/47 inicial; `access.test.cjs:116`, S4-08/09 y `deleteAssignment`/purga exigen delete propietario | **Corregido el test**, conservando rechazo a alumno y otro entrenador. Ninguna regla debilitada |
| H11 Unidades/nutrientes del scanner inconsistentes | Alta | `food_scanner_page.dart:42,172,209,629`; estimación 100 g, cambiar a 1 unidad: escala 1/100 sin equivalencia. Catálogo puede cambiar nutrientes al guardar respecto de preview | **Abierto**. Definir conversiones/masa por unidad o impedir unidades incompatibles antes de guardar; validar preview = registro = totales |
| H12 Concurrencia/valores editados/cambio de cuenta del scanner | Alta | `_pick` setState después de await sin guard previo; `_save` no captura UID inmutable ni tiene guard inicial; qty admite NaN y los controles siguen editables durante guardado | **Abierto**, inspección de código; faltan reproducciones nativas y tests de widget para doble toque, cancelación durante picking y cambio A→B |
| H13 Eliminación deja referencias personales | Alta | `store.dart:1039` omite completions, grupos propietarios, groupInvites y memberships no presentes en `_groupId`; reglas impiden delete de grupos/invitaciones y de completions por alumno | **Abierto**, confirmado por flujo/cobertura de rutas; prueba de residuos preparada pero no ejecutada. Requiere solución autorizada de servidor/política para terceros |
| H14 Borrado no drena ni bloquea escrituras | Alta | `_saveQueue`, pulls de FoodService/WaterService y sesiones siguen activos hasta reset final | **Abierto**, riesgo de carrera identificado; no afirmar reproducción de recreación sin ejecutar la prueba concurrente |
| H15 Reglas admiten aiSource sin tipo/tamaño y payloads anidados poco acotados | Media | `firestore.rules:56,174,184`; hasOnly permite aiSource, pero no valida su tipo; exercises/snapshot tienen validación parcial | **Abierto**, revisión de reglas; falta prueba adversarial específica de cada payload |
| H16 Rol visual por email difiere del rol autorizado | Media | `firebase_profile_repository.dart:71` habilita UI por email; `firestore.rules:10,129` exige claim trainer | **Abierto**, el rol visual no otorga permiso real. Probar una cuenta sintética sin claim antes de aceptar flujo entrenador |
| H18 Límites de peso discrepantes | Media | `store.dart` acepta >0 y <500; `firestore.rules:27` exige ≥20 y ≤500. Una medición de 19 puede quedar pendiente/rechazada; 500 se acepta en backend y se rechaza en cliente | **Abierto**, acordar un rango común y probar ambos extremos en UI/cliente/reglas |
| H17 Historial de pesos/cargas local | Media | `_kWeights/_kExerciseWeights` solo se guardan en preferencias | **Abierto** si se exige recuperación en otro dispositivo. Perfil remoto no equivale a sincronizar historial |

Las correcciones son locales. La política de grupos afecta datos de terceros: transferir propiedad, archivar, anonimizar o borrar no son equivalentes. No se escogió ni ejecutó una política destructiva.

## Discrepancias documentales

- Sprint 6 dice 153 tests y Sprint 7 dice 192; Sprint 8 cita 15 pruebas y no demuestra eliminación real. La suite inicial actual tuvo 226, y varias pruebas históricas de peso/logros/borrado replican lógica en funciones locales. Se añadieron pruebas contra métodos/widgets reales sin retirar las aserciones históricas para ocultar fallos.
- Sprint 7 y comentarios de `ai_config.dart` dicen `gemini-3.8-flash`; la constante efectiva es `gemini-3.5-flash-lite`. El título del commit `f7afe67` habla de 2.5 aunque el código actual no usa ese modelo.
- Documentación antigua dice que App Check no está activado; `main.dart` sí ejecuta activate. Eso no demuestra tokens registrados ni enforcement correcto. La documentación oficial vigente informa enforcement automático.
- Sprint 8 dice que el contexto del coach incluye nombre: el `_buildContext` actual lo excluye.
- El ejemplo E2E de Sprint 8 describe aiSource igual al nombre de modelo; el cliente usa `AI estimate` y, tras esta corrección, `AI catalog match` para coincidencias de catálogo.
- El mínimo de iOS del piloto se documenta como 14; el Podfile/target actual exige **18.6**. Corregir alcance/dispositivos de piloto antes de distribución.
- El test de integración antiguo llamado “fallo simulado → pendingWrite” solo hacía onboarding; su título no demuestra desconexión real. La regresión offline de esta auditoría usa un fallo de repository explícito, y se etiqueta como simulada.
- La planilla `kpi_coach_30_mediciones.md` es evidencia histórica declarada, no una nueva ejecución ni un piloto con 15 personas identificables. No se reutiliza para declarar p95 o éxito actual del proveedor.

El script `validation/sprints_6_7_8/run_local.sh` reproduce analyzer, Flutter y reglas, guarda una carpeta nueva por ejecución y omite emuladores si sus puertos están ocupados. No fue usado como sustituto de las ejecuciones individuales documentadas; se verificó su sintaxis con `sh -n`.

## Para reproducir y desbloquear

Primero liberar varios GiB adicionales de espacio por decisión del propietario del equipo; evitar borrar fuentes o artefactos que deban conservarse. Repetir el build nativo y aislar `CompileC` si vuelve a fallar con disco suficiente. Instalar/configurar Android SDK en una estación apropiada para pruebas Android.

```sh
flutter pub get
flutter analyze
flutter test --reporter expanded

# Terminal 1: proyecto demo exclusivamente; verificar puertos libres.
JAVA_HOME=/opt/homebrew/opt/openjdk@21/libexec/openjdk.jdk/Contents/Home \
PATH=/opt/homebrew/opt/openjdk@21/bin:$PATH \
firebase emulators:start --project demo-vigoriafit --only auth,firestore

# Terminal 2, secuencial: no ejecutar ambas suites al mismo tiempo.
node --test --test-concurrency=1 test/firestore/*.test.cjs
flutter test integration_test/emulator_offline_test.dart \
  -d 497AFAF8-1A12-4152-AE0B-3F21FD23D50C --reporter expanded

# Consulta real al proveedor, separada de los tests demo y solo con App Check válido.
flutter test integration_test/ai_provider_smoke_test.dart \
  -d 497AFAF8-1A12-4152-AE0B-3F21FD23D50C \
  --dart-define=QA_REAL_AI=true --reporter expanded
```

La integración de borrado contiene una aserción deliberadamente exigente de ausencia de residuos. No convertirla en `expect(exists, true)` para obtener verde. Su fixture incluye 401 documentos en cada colección privada, membership local, otra membership, completion, grupo propietario e invitación; tras borrar se comprueban raíz, health_profile, colecciones, Auth, caché y recreación tardía. Las cuentas/datos son sintéticos del proyecto demo. No cubre todavía todos los fallos parciales ni Google OAuth.

## Criterios restantes de cierre

1. **Sprint 6:** ejecutar permisos/GPS/ajustes y barrio manual en dispositivo; recorrer alta/edición/borrado/reinicio/logout offline; comprobar selector/gráficas kg/lb con datos reales de sesiones; completar fronteras de todos los logros y confirmar avisos en la app; acordar si historial debe sincronizarse entre dispositivos.
2. **Sprint 7:** corregir equivalencias de unidades y consistencia preview/guardado; bloquear entradas no finitas y carreras del scanner; probar consentimiento, cancelar picking, doble toque, fallos parciales y cambio de sesión; ejecutar coach e imagen autorizada contra proveedor con App Check válido; medir nuevamente latencias y evaluar errores/jailbreak real sin confundir mocks con proveedor.
3. **Sprint 8:** definir política de grupos y un borrado completo/reintentable con barrera de escrituras; ejecutar y aprobar fixture >400 y búsqueda de residuos en todas las rutas; probar reauth email y Google, inicialización Android/iOS y recorrido snapshot/adherencia; resolver analyzer pendiente, producir artefactos verificables; aportar evidencia de reglas desplegadas vinculada al archivo auditado y del piloto ≥15 con métricas reproducibles.

No se solicita despliegue ni permisos de producción para continuar pruebas locales. Los bloqueos externos no se sustituyen por aprobaciones ficticias.
