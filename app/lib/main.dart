import 'package:flutter/material.dart';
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
  SharedPreferences? themePreferences;
  final initialRecovery = kIsWeb && Uri.base.queryParameters['recovery'] == '1';

  if (configurationError == null) {
    try {
      themePreferences = await SharedPreferences.getInstance();
    } on Exception {
      // Theme storage is optional during startup.
    }
    try {
      await Supabase.initialize(
        url: config.url,
        publishableKey: config.publishableKey,
        debug: false,
        authOptions: FlutterAuthClientOptions(
          localStorage: kIsWeb ? null : SecureSessionStorage(config.url),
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
      auth = SupabaseAuthService(client);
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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final app = await widget.initialize();
      if (mounted) setState(() => _app = app);
    });
  }

  @override
  Widget build(BuildContext context) =>
      _app ??
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(Brightness.light),
        home: const Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image(
                  image: AssetImage('assets/brand/icon.png'),
                  width: 96,
                  height: 96,
                ),
                SizedBox(height: 16),
                Text(
                  'CashRadar',
                  style: TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
                ),
                SizedBox(height: 24),
                CircularProgressIndicator(),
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
    this.configurationError,
    this.initialRecovery = false,
    this.themePreferences,
  });

  final HealthCheck? check;
  final AuthService? auth;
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
        initialRecoveryProvider.overrideWithValue(initialRecovery),
        themePreferencesProvider.overrideWithValue(themePreferences),
      ],
      child: const CashRadarRouterApp(),
    );
  }
}
