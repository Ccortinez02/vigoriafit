# Reporte para Codex — Retomada de QA Sprint 6
**Fecha:** 2026-11-30  
**Preparado por:** ccortinez@soluciones.cl  
**Propósito:** Permite a Codex retomar exactamente desde donde quedó.

---

## 1. Espacio en Disco

| Momento | Espacio libre |
|---------|--------------|
| Inicio de sesión | 6.9 GB (97% lleno) |
| Ahora | ~20 GB (37% lleno) |

**El bloqueador original fue eliminado.** Ya hay espacio suficiente para compilar una instalación completa.

---

## 2. Qué se limpió (todo regenerable)

| Item | Tamaño liberado |
|------|----------------|
| DerivedData stale (Nov 21 y Oct 12) | 1.9 GB |
| NPM cache (~/.npm) | 4.1 GB |
| Gradle caches (~/.gradle/caches) | 843 MB |
| Flutter build/vigoriafit | 860 MB |
| Homebrew cache | 430 MB |
| iOS DeviceSupport iPhone15,4 27.2.1 | 7.0 GB |
| pub-cache/hosted | 783 MB |
| CoreSimulator logs | ~20 MB |

---

## 3. Estado de los Simuladores (todos booted)

| Nombre | UDID | Estado |
|--------|------|--------|
| iPhone 18 Pro | 497AFAF8-1A12-4152-AE0B-3F21FD23D50C | Booted |
| **Vigoria QA S6 I1** | **FE4810E9-8F12-40F0-8A15-F4FA45213085** | **Booted** |
| **Vigoria QA S6 I2** | **3E95C2C8-B23C-46D4-B55D-C0B56768AEAA** | **Booted** |

---

## 4. Instalación I2 (ya compilada y lista)

**Ruta:** `/tmp/vigoria-s6-acceptance/`  
**Commit:** `062c4e3`  
**Estado:** ✅ Compilada y lista (Nov 30 13:53-13:58)  

| Archivo | Valor |
|---------|-------|
| Binario | `/tmp/vigoria-s6-acceptance/build/ios/Debug-iphonesimulator/Runner.app/Runner` |
| SHA-256 | `faf29b27cbbeafd7b4b520ca68c64d27dec0f77f38e04c2f58b05bb5d1073349` |
| QA_INSTALL | `I2` |
| USE_EMULATOR | `false` |
| ALLOW_QA_WRITES | `true` |
| Simulador destino | Vigoria QA S6 I2 (3E95C2C8) |

```bash
# Verificar que el binario existe:
ls -lh /tmp/vigoria-s6-acceptance/build/ios/Debug-iphonesimulator/Runner.app/Runner
```

---

## 5. Instalación I1 — Directorio listo, build pendiente

**Ruta:** `/tmp/vigoria-s6-install2/`  
**Commit:** `062c4e3` (mismo que I2)  
**Estado:** ⚠️ Directorio preparado, `flutter pub get` ✅, build NO completado  

La instalación I1 NO puede completarse con `flutter build ios` ni `xcodebuild` directamente porque:
- La compilación de Codex usa `flutter drive` (que genera un listener.dart como target)
- El script de QA requiere el controlador QA activo en `http://127.0.0.1:19010`

### Comando para compilar e instalar I1 cuando Codex retome:

```bash
cd /tmp/vigoria-s6-install2

# Paso 1: Compilar y ejecutar con flutter drive (igual que hizo Codex para I2)
flutter drive \
  --target integration_test/qa_remote_acceptance_test.dart \
  -d FE4810E9-8F12-40F0-8A15-F4FA45213085 \
  --dart-define=QA_INSTALL=I1 \
  --dart-define=USE_EMULATOR=false \
  --dart-define=ALLOW_QA_WRITES=true \
  --no-pub
```

> **Nota:** `flutter drive` requiere que el controlador QA esté activo en `http://127.0.0.1:19010`.
> Compilará la app con el test listener embebido (como en I2) e instalará en el simulador I1.

### Alternativa si flutter drive falla (xcodebuild + ONLY_ACTIVE_ARCH):

Se verificó que xcodebuild con `ONLY_ACTIVE_ARCH=YES ARCHS=arm64` SÍ funciona (evita el bug de lipo arm64 x86_64):

```bash
# Paso 1: Generar configuración flutter
flutter build ios --config-only --simulator \
  --dart-define=QA_INSTALL=I1 \
  --dart-define=USE_EMULATOR=false \
  --dart-define=ALLOW_QA_WRITES=true \
  --no-pub

# Paso 2: Compilar con xcodebuild arm64-only
xcodebuild \
  -workspace ios/Runner.xcworkspace \
  -scheme Runner \
  -configuration Debug \
  -destination "id=FE4810E9-8F12-40F0-8A15-F4FA45213085" \
  ONLY_ACTIVE_ARCH=YES \
  VALID_ARCHS=arm64 \
  ARCHS=arm64 \
  build

# Paso 3: Copiar desde DerivedData al directorio de build
# (el BUILT_PRODUCTS_DIR de xcodebuild se muestra en el log de compilación)

# Paso 4: Instalar en simulador
xcrun simctl install FE4810E9-8F12-40F0-8A15-F4FA45213085 \
  build/ios/Debug-iphonesimulator/Runner.app
```

---

## 6. DerivedData preservado

| Entrada | WorkspacePath | Preservar |
|---------|--------------|-----------|
| Runner-byuqkyuzuzanvibprsbyhpsskpeq (3.9 GB) | `/tmp/vigoria-s6-acceptance` (I2) | ✅ No tocar |
| Runner-cdapjyrflxbvlcaojrhdetxtsyvk (3.9 GB) | `/tmp/vigoria-s6-install2` (I1 attempt) | ⚠️ Limpiar y reconstruir |
| Runner-dbkwmbouhosfcwhibgldafpucjug (2.4 GB) | `/vigoriafit` (nuestro proyecto) | ✅ No tocar |

---

## 7. Script QA de Codex

```bash
# Ruta del script de Codex (no modificado):
cat /tmp/vigoria-s6-acceptance/validation/sprints_6_7_8/run_local.sh

# Endpoint del controlador QA:
# http://127.0.0.1:19010

# Tests de aceptación:
# /tmp/vigoria-s6-acceptance/integration_test/qa_remote_acceptance_test.dart
```

---

## 8. Estado del Sprint 8 (nuestro trabajo — rama ccortinez/sprint-8-seguridad-entrenadores)

| Suite | Resultado | Commit |
|-------|-----------|--------|
| Flutter unit/widget | 390/390 PASS | 21ba830 |
| Firestore Rules | 67/67 PASS | — |
| CF HTTP | 10/10 PASS | — |
| CF delete | 6/6 PASS | — |
| S6 integration | 9/9 PASS | — |
| S7 integration | 9/9 PASS | — |
| S8 integration (nuevo) | 9/9 PASS | — |

**Defecto H18 corregido** en `lib/pages/progress_page.dart` — validación canónica de peso imperial.  
**PR #4 en Draft** apunta a `ccortinez/sprint-7-inteligencia-artificial`.

---

*Restricciones respetadas: sin Blaze, sin Firebase remoto, sin merge, sin Sprint 9.*  
*Sin modificar /tmp/vigoria-s6-acceptance/, DerivedData de Codex, ni simuladores QA.*
