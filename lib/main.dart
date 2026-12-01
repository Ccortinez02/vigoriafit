import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'firebase_options.dart';
import 'core/theme.dart';
import 'debug/network_controller.dart';
import 'pages/auth_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/root_page.dart';
import 'services/notifications.dart';
import 'services/store.dart';

// Activado con --dart-define=USE_EMULATOR=true. Nunca activar en producción.
const _useEmulator = bool.fromEnvironment('USE_EMULATOR');

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  Object? startupError;
  StackTrace? startupStack;
  try {
    // En modo emulador el GoogleService-Info.plist debe contener opciones demo
    // (fake-api-key / demo-vigoriafit) para evitar error [core/duplicate-app]:
    // Firebase iOS SDK 11+ auto-configura desde el plist antes de main() y la
    // platform interface lanza si la API key del plist no coincide con _options.
    if (_useEmulator) {
      await Firebase.initializeApp(
        options: const FirebaseOptions(
          apiKey: 'fake-api-key',
          appId: '1:123456789:ios:abcdef123456',
          messagingSenderId: '123456789',
          projectId: 'demo-vigoriafit',
        ),
      );
    } else {
      await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    }
    // App Check: protege Firebase AI Logic contra uso no autorizado.
    // USE_EMULATOR=true → se omite App Check (el emulador no lo valida y
    //   AppleProvider.debug bloquea indefinidamente sin token en consola).
    // kDebugMode → proveedor debug (requiere token registrado en consola).
    // Producción → App Attest (iOS) / Play Integrity (Android).
    // La activación se aísla en su propio try-catch porque Play Integrity falla
    // en APKs distribuidos fuera de Google Play (ej. Firebase App Distribution).
    // Como App Check enforcement está desactivado, el fallo es no-fatal y todos
    // los servicios de Firebase siguen operativos.
    if (!_useEmulator) {
      if (kDebugMode) {
        // Debug: activar sincrónicamente para que los tests puedan usar el provider.
        try {
          await FirebaseAppCheck.instance.activate(
            androidProvider: AndroidProvider.debug,
            appleProvider: AppleProvider.debug,
          );
        } catch (appCheckError) {
          debugPrint('[AppCheck] activate debug no-fatal: $appCheckError');
        }
      } else {
        // Release: Play Integrity puede fallar en APKs distribuidos fuera de
        // Google Play (FAD). App Attest puede fallar en dispositivos sin
        // soporte. Se awaita con try-catch para que Firebase quede inicializado
        // en orden antes del primer acceso a Firestore. App Check enforcement
        // está desactivado → el fallo es no-fatal y todos los servicios siguen
        // operativos.
        try {
          await FirebaseAppCheck.instance.activate(
            androidProvider: AndroidProvider.playIntegrity,
            appleProvider: AppleProvider.appAttest,
          );
        } catch (appCheckError) {
          debugPrint('[AppCheck] activate release no-fatal: $appCheckError');
        }
      }
    }
    if (_useEmulator) {
      // Los emuladores escuchan solo en 127.0.0.1 (firebase.json).
      // Android requiere "adb reverse tcp:PORT tcp:PORT" para que localhost
      // en el emulador Android apunte al host. iOS usa localhost directamente.
      const emulatorHost = 'localhost';
      await FirebaseAuth.instance.useAuthEmulator(emulatorHost, 9099);
      // Desactivar persistencia offline ANTES de useFirestoreEmulator para que
      // useFirestoreEmulator preserve el flag vía copyWith. Sin esto el SDK iOS
      // confirma transacciones localmente sin esperar ACK del servidor, lo que
      // rompe las pruebas de integración que verifican datos vía REST.
      FirebaseFirestore.instance.settings =
          const Settings(persistenceEnabled: false, cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED);
      FirebaseFirestore.instance.useFirestoreEmulator(emulatorHost, 8080);
      FirebaseFunctions.instanceFor(region: 'us-central1')
          .useFunctionsEmulator(emulatorHost, 5001);
      // Aplicar flags de prueba ANTES de cargar el perfil para que el estado
      // de red esté listo cuando _restoreAccount empiece a llamar a Firestore.
      await DebugNetworkController.applyStartupFlags();
      await DebugNetworkController.start();
    }
    await initializeDateFormatting('es', null);
    // En modo emulador no se solicitan permisos de notificaciones para no
    // bloquear la UI con el diálogo del sistema durante pruebas automatizadas.
    if (!_useEmulator) await Notifications.init();
    // En modo emulador (pruebas de integración), el singleton AppStore
    // no se inicializa: cada test gestiona su propio estado para evitar
    // que las operaciones de fondo del singleton interfieran con las pruebas.
    if (!_useEmulator) await AppStore.instance.load();
  } catch (e, st) {
    startupError = e;
    startupStack = st;
  }
  runApp(
    startupError != null
        ? _StartupErrorApp(error: startupError, stack: startupStack)
        : const VigoriaFitApp(),
  );
}

/// Si algo falla al iniciar (Firebase, datos guardados, notificaciones),
/// mostramos el error en pantalla en vez de dejar que el proceso se cierre
/// solo — así se puede diagnosticar con una simple captura de pantalla.
class _StartupErrorApp extends StatelessWidget {
  final Object? error;
  final StackTrace? stack;
  const _StartupErrorApp({required this.error, required this.stack});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFF141110),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'VigoriaFit no pudo iniciar',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SelectableText(
                    '$error',
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  const SizedBox(height: 14),
                  SelectableText(
                    '$stack',
                    style: const TextStyle(color: Colors.white38, fontSize: 10),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Pantalla de error de sesión con estado de reintento visible.
/// Muestra "Reintentando..." mientras la operación está en curso para que
/// los usuarios vean feedback inmediato al tocar "Reintentar".
class _SessionErrorScreen extends StatefulWidget {
  final String message;
  final Future<void> Function() onRetry;
  final Future<void> Function() onLogout;
  const _SessionErrorScreen({
    required this.message,
    required this.onRetry,
    required this.onLogout,
  });

  @override
  State<_SessionErrorScreen> createState() => _SessionErrorScreenState();
}

class _SessionErrorScreenState extends State<_SessionErrorScreen> {
  bool _retrying = false;
  bool _loggingOut = false;

  Future<void> _retry() async {
    if (_retrying || _loggingOut) return;
    setState(() => _retrying = true);
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _logout() async {
    if (_retrying || _loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await widget.onLogout();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.message, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: (_retrying || _loggingOut) ? null : _retry,
                  child: _retrying
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Reintentar'),
                ),
                TextButton(
                  onPressed: (_retrying || _loggingOut) ? null : _logout,
                  child: _loggingOut
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Cerrar sesión'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class VigoriaFitApp extends StatelessWidget {
  const VigoriaFitApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppStore.instance,
      builder: (context, _) {
        return MaterialApp(
          key: ValueKey(AppStore.instance.currentUid),
          title: 'VigoriaFit',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: AppStore.instance.themeMode,
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('es'),
            Locale('en'),
          ],
          builder: (context, child) {
            // La barra de navegación del sistema (abajo) y la de estado
            // (arriba) también deben seguir el tema, si no quedan negras
            // incluso en modo claro.
            SystemChrome.setSystemUIOverlayStyle(
              SystemUiOverlayStyle(
                systemNavigationBarColor: AppColors.bg,
                systemNavigationBarIconBrightness: AppColors.dark
                    ? Brightness.light
                    : Brightness.dark,
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: AppColors.dark
                    ? Brightness.light
                    : Brightness.dark,
              ),
            );
            return child!;
          },
          home: Builder(
            builder: (_) {
              final s = AppStore.instance;
              if (!s.loaded) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }
              if (s.sessionError != null) {
                return _SessionErrorScreen(
                  message: s.sessionError!,
                  onRetry: s.retryProfile,
                  onLogout: s.logout,
                );
              }
              if (!s.authed) return const AuthPage();
              if (!s.onboarded) return const OnboardingPage();
              return const RootPage();
            },
          ),
        );
      },
    );
  }
}
