# Registro de Cambios y Respaldo — 5 de diciembre de 2026

**Rama origen:** `steven-test`  
**Rama destino:** `feature/rutinas-ia`  
**Base:** `main` (merge `56253ef`)

---

## 1. Nutrición y Open Food Facts
- **`lib/services/open_food_facts_service.dart`** *(nuevo)*:
  - Integración con la API pública de Open Food Facts (`world.openfoodfacts.org/cgi/search.pl`) como complemento online al catálogo local USDA.
  - `page_size: 30`, timeout de 14 s con 1 reintento automático y fallback por palabra clave.
  - Detección automática de bebestibles (categorías, envase `ml`/`l`/`cl` o palabras clave) para asignarlos en `ml` en lugar de `g`.
  - Validación física de calorías contra macronutrientes (`4*P + 4*C + 9*F`) para corregir datos corruptos de Open Food Facts (ej. >900 kcal/100g o calorías infladas con 0 g de macros).
- **`lib/pages/nutrition_page.dart`**:
  - Búsqueda automática en Open Food Facts con debounce de 500 ms al escribir 3+ caracteres, dando prioridad arriba a los alimentos locales USDA.
  - Al editar un registro guardado (Open Food Facts o escaneado), reconstruye el alimento desde su snapshot para ir directo a editar gramaje y momento sin volver al buscador.

---

## 2. Perfil, Cálculo Nutricional y Reglas Firestore
- **`lib/models/profile.dart`**:
  - Agregado `Sex` (`Hombre` `+5` / `Mujer` `-161`) a `Profile` y a la fórmula Mifflin-St Jeor en `dailyKcal`.
  - Agregado `Goal.recomp` (`Recomposición`: bajar grasa y ganar músculo a la vez, con `-5 %` de calorías sobre mantenimiento y `2,1 g/kg` de proteína).
- **`lib/pages/onboarding_page.dart`**:
  - Agregado selector de género (`Hombre` / `Mujer`) en el paso de datos corporales.
- **`firestore.rules`**:
  - Actualizada la validación `validBasic` a `d.goal <= 4` para permitir el objetivo `Recomposición`.

---

## 3. Ajustes (UI/UX)
- **`lib/pages/settings_page.dart`**:
  - Agregado selector de género en **Tu cuerpo**.
  - Edición manual numérica al tocar los valores de Edad, Estatura, Peso actual y Peso meta (con liberación diferida del `TextEditingController` para evitar error al cerrar el diálogo).
  - **Condiciones de salud** y **Alergias / intolerancias** convertidas a resumen tocable con `showModalBottomSheet`.
  - Categorías agrupadas en recuadros (`_sectionCard`) con bordes suavizados (`alpha: 0.4`) y jerarquía visual.
  - Descripción dinámica del objetivo seleccionado y mini descripción debajo de **Nivel**.
  - Aviso explícito en `_deleteAccountFlow` si no hay sesión activa.

---

## 4. Rendimiento y Compilación Android
- **`lib/main.dart`**:
  - `FirebaseAppCheck.instance.activate(...)` sin `await` bloqueante.
  - `initializeDateFormatting`, `Notifications.init()` y `AppStore.instance.load()` ejecutados en paralelo con `Future.wait`.
- **`android/gradle/wrapper/gradle-wrapper.properties`**:
  - Gradle actualizado de `9.1.0` a `9.3.1`.
- **`android/settings.gradle.kts`**:
  - Android Gradle Plugin (AGP) actualizado de `9.0.1` a `9.1.1`.
