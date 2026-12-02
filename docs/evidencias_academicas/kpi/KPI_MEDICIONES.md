# VigoriaFit — KPI y SLA: Mediciones Reales

**Fecha de medición:** 2026-12-02  
**Versión:** 1.6.2 (rc9, commit `96c4181`)  
**Proyecto Firebase:** vigoria-fe224  

---

## 1. KPI con evidencia real medida

### 1.1 Latencia Firestore (producción, Node.js local → Google Cloud)

**Metodología:**  
- Instrumento: `Date.now()` antes y después de cada `.get()` en Node.js  
- Ambiente: macOS (Apple M-series) → red WiFi doméstica → Internet → Firestore vigoria-fe224  
- Repeticiones: 10 por caso  
- Limitación: incluye latencia de red local + Internet; NO incluye procesamiento Flutter/Dart  

| Operación | min (ms) | media (ms) | mediana (ms) | max (ms) |
|-----------|---------|-----------|-------------|---------|
| Lectura perfil usuario (`users/{uid}`) | 15 | 104 | 49 | 578 |
| Lectura grupo (`groups/{id}`) | 15 | 34 | 17 | 112 |
| Query completions (WHERE userId, limit 10) | 16 | 23 | 20 | 45 |
| Query assignments (WHERE status=active, limit 5) | 17 | 19 | 18 | 28 |

**Interpretación:**  
- La lectura de perfil (primera en sesión) tiene media alta (104 ms) por cold-path del SDK; mediana de 49 ms es más representativa del estado estable.  
- Queries con índice responden en 19–23 ms de media: dentro de márgenes habituales para Firestore.  
- El valor máximo de 578 ms corresponde al primer request (inicialización de conexión gRPC).  

**SLA comparado:** No existe un SLA formal definido para Firestore en la documentación del proyecto. Los valores medidos son coherentes con el rango típico de Firestore (10–200 ms p50 en producción).

### 1.2 Tests automatizados (suite completa)

| Métrica | Valor | Fecha | Ambiente |
|---------|-------|-------|---------|
| Unit tests (flutter test) | 396/396 (100 %) | 2026-12-01 | macOS local |
| Unit tests en CI | 396/396 (100 %) | 2026-12-02 | GitHub Actions ubuntu-latest |
| Integration tests | 30/30 (100 %) | 2026-12-01 | Firebase Emulator local |
| E2E manuales | 10/10 (100 %) | 2026-12-01 | Emulador Android API 34 |

### 1.3 Cobertura de código (RNF06)

| Métrica | Valor |
|---------|-------|
| Líneas cubiertas | 1.843 |
| Líneas totales | 3.537 |
| **Cobertura global** | **52,1 %** |
| Meta RNF06 | 80 % |
| **Brecha** | **−27,9 puntos porcentuales** |

**Análisis de la brecha (honesto):**  
La cobertura de 52,1 % no alcanza la meta del 80 % establecida en RNF06. La causa principal es la baja cobertura del módulo `services/` (40,5 %), que concentra el 61,8 % de las líneas totales.

No se afirma que estos servicios sean imposibles de probar. Pueden ser testados con mocks más exhaustivos y/o con integration tests instrumentados para lcov. La baja cobertura refleja que las pruebas unitarias priorizaron la lógica de modelos y páginas, mientras los servicios se verificaron mediante integration tests que lcov no contabiliza.

**Opciones para cerrar la brecha (trabajo futuro):**
1. Agregar mocks para `firebase_profile_repository.dart`, `auth_service.dart`, `trainer_service.dart`
2. Configurar cobertura combinada (unit + integration) si el tooling lo permite
3. Revisar y ajustar la meta RNF06 con el equipo académico (documentar el criterio real)

---

## 2. KPI sin evidencia real medida

| KPI | Meta definida | Estado | Razón |
|-----|--------------|--------|-------|
| Tiempo inicio aplicación (cold start) | < 3 s | ❌ No medido | Requiere dispositivo físico con cronómetro o Firebase Performance SDK |
| Tiempo carga pantalla principal | < 1 s | ❌ No medido | No instrumentado en código |
| Latencia Firestore en cliente Flutter | < 500 ms | ⚠️ Medido a nivel Node.js (proxy) | Flutter añade overhead de deserialización |
| Tiempo respuesta Coach IA (Gemini) | < 5 s | ⚠️ Medido informalmente (S7) | Sin registro formal; Sprint 7 reportó ~2–4 s |
| Tiempo procesamiento escáner | < 3 s | ⚠️ Medido informalmente (S7) | Sin registro formal |
| Sincronización offline → online | < 2 s | ❌ No medido | Requiere prueba de conectividad controlada |
| Tasa de crash | < 1 % | ❌ No medido | Firebase Crashlytics no activo en rc9 |

---

## 3. Medición de cold start (propuesta sin modificar app)

**Metodología posible sin modificar el código:**
```bash
# Iniciar emulador Android
emulator -avd Pixel_5_API_34 &
adb wait-for-device

# Medir con am start -W (reporta TotalTime)
for i in $(seq 1 5); do
  adb shell am force-stop com.vigoriafit.vigoriafit
  adb shell am start-activity -W \
    -n com.vigoriafit.vigoriafit/.MainActivity \
    | grep "TotalTime"
done
```

Esta prueba requiere el emulador Android en ejecución. No fue ejecutada en esta sesión porque el emulador no estaba activo durante la medición. Se propone como evidencia complementaria para la defensa.
