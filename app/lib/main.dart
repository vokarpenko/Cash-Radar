import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/auth_navigation.dart';
import 'app/cash_radar_app.dart';
import 'app/app_theme.dart';
import 'app/theme_preference.dart';
import 'config/app_config.dart';
import 'features/auth/auth_service.dart';
import 'features/auth/fast_login.dart';
import 'features/auth/local_lock.dart';
import 'features/auth/secure_session_storage.dart';
import 'health/health_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (kIsWeb) usePathUrlStrategy();
  runApp(StartupApp(initialize: _initializeApp));
}

Future<Widget> _initializeApp() async {
  final config = AppConfig.fromEnvironment();
  var configurationError = config.validationError;
  HealthCheck? check;
  AuthService? auth;
  FastLoginController? fastLogin;
  SharedPreferences? themePreferences;
  final initialRecovery = kIsWeb && Uri.base.queryParameters['recovery'] == '1';

  if (configurationError == null) {
    try {
      themePreferences = await SharedPreferences.getInstance();
    } on Exception {
      // Theme storage is optional during startup.
    }
    try {
      FastLoginRecord? record;
      var storageAvailable = true;
      if (fastLoginAndroid) {
        try {
          record = await FastLoginRecord.read(config.url);
        } catch (_) {
          // If the enrollment marker is unreadable, do not try a cached session.
          storageAvailable = false;
        }
      }
      final managedAndroid =
          fastLoginAndroid &&
          (fastLoginEnabled || record != null || !storageAvailable);
      final storage = SecureSessionStorage(
        config.url,
        persistent: storageAvailable && record == null,
      );
      await Supabase.initialize(
        url: config.url,
        publishableKey: config.publishableKey,
        debug: false,
        authOptions: FlutterAuthClientOptions(
          autoRefreshToken: !managedAndroid,
          localStorage: kIsWeb ? null : storage,
        ),
      );
      final client = Supabase.instance.client;
      if (client.auth.currentSession?.isExpired == true) {
        try {
          await client.auth.refreshSession().timeout(
            const Duration(seconds: 15),
          );
        } catch (_) {
          // The auth state determines whether to show sign-in after a failed refresh.
        }
      }
      if (managedAndroid) {
        fastLogin = FastLoginController(
          config: config,
          auth: client.auth,
          storage: storage,
          record: record,
        );
      }
      auth = SupabaseAuthService(client, fastLogin: fastLogin);
      check = () async =>
          await Supabase.instance.client.rpc('cash_radar_health') == 'ok';
    } catch (_) {
      configurationError =
          'Не удалось инициализировать Supabase. Проверьте конфигурацию.';
    }
  }

  return CashRadarApp(
    check: check,
    auth: auth,
    fastLogin: fastLogin,
    localLockEnabled: localLockSupported,
    configurationError: configurationError,
    initialRecovery: initialRecovery,
    themePreferences: themePreferences,
  );
}

class StartupApp extends StatefulWidget {
  const StartupApp({super.key, required this.initialize});

  final Future<Widget> Function() initialize;

  @override
  State<StartupApp> createState() => _StartupAppState();
}

class _StartupAppState extends State<StartupApp> {
  Widget? _app;
  Widget? _initializedApp;
  bool _animationFinished = false;

  void _showAppWhenReady() {
    if (mounted && _animationFinished && _initializedApp != null) {
      setState(() => _app = _initializedApp);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final app = await widget.initialize();
      if (!mounted) return;
      _initializedApp = app;
      _showAppWhenReady();
    });
  }

  @override
  Widget build(BuildContext context) =>
      _app ??
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(Brightness.light),
        // Leave the initial deep link for the application router.
        builder: (_, _) => AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Color(0xffffd000),
            statusBarIconBrightness: Brightness.dark,
            systemNavigationBarColor: Color(0xffffd000),
            systemNavigationBarIconBrightness: Brightness.dark,
            systemNavigationBarContrastEnforced: false,
          ),
          child: Scaffold(
            backgroundColor: const Color(0xffffd000),
            body: Stack(
              alignment: Alignment.center,
              children: [
                const Center(
                  child: Image(
                    image: AssetImage('assets/brand/startup_logo.png'),
                    width: 128,
                    height: 128,
                  ),
                ),
                Center(
                  child: Transform.translate(
                    offset: const Offset(0, 128),
                    child: Builder(
                      builder: (context) => TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: 1),
                        duration: MediaQuery.disableAnimationsOf(context)
                            ? Duration.zero
                            : const Duration(milliseconds: 550),
                        curve: Curves.easeOutCubic,
                        onEnd: () {
                          _animationFinished = true;
                          _showAppWhenReady();
                        },
                        builder: (context, value, child) => Opacity(
                          opacity: value,
                          child: Transform.translate(
                            offset: Offset(0, 18 * (1 - value)),
                            child: child,
                          ),
                        ),
                        child: const Text(
                          'CashRadar',
                          style: TextStyle(
                            color: Color(0xff20201e),
                            fontSize: 32,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}

class CashRadarApp extends StatelessWidget {
  const CashRadarApp({
    super.key,
    this.check,
    this.auth,
    this.fastLogin,
    this.localLockEnabled = false,
    this.configurationError,
    this.initialRecovery = false,
    this.themePreferences,
  });

  final HealthCheck? check;
  final AuthService? auth;
  final FastLoginController? fastLogin;
  final bool localLockEnabled;
  final String? configurationError;
  final bool initialRecovery;
  final SharedPreferences? themePreferences;

  @override
  Widget build(BuildContext context) {
    final service = auth;
    if (service == null) {
      return MaterialApp(
        title: 'CashRadar',
        theme: buildAppTheme(Brightness.light),
        home: HealthScreen(
          check: check,
          configurationError: configurationError,
        ),
      );
    }
    return ProviderScope(
      overrides: [
        authServiceProvider.overrideWithValue(service),
        fastLoginProvider.overrideWithValue(fastLogin),
        localLockEnabledProvider.overrideWithValue(localLockEnabled),
        initialRecoveryProvider.overrideWithValue(initialRecovery),
        themePreferencesProvider.overrideWithValue(themePreferences),
      ],
      child: const CashRadarRouterApp(),
    );
  }
}
